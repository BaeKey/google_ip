#!/usr/bin/env bash
set -euo pipefail

PYTHON_BIN="/app/.venv/bin/python"
APP_SCRIPT="/app/reanchor.py"
REANCHOR_HOME="${REANCHOR_HOME:-/data}"
mkdir -p "${REANCHOR_HOME}"

# 如果传入了命令行参数，直接作为单次 CLI 命令执行并退出
# 例如：
#   docker run --rm <image> regions
#   docker run --rm <image> probe --region JP-Tokyo
#   docker run --rm <image> run --region JP-Tokyo --dry-run
if [ "$#" -gt 0 ]; then
    exec "${PYTHON_BIN}" "${APP_SCRIPT}" "$@"
fi

# 未传参数时：进入容器内常驻定时执行模式
if [ -n "${TZ:-}" ] && [ -f "/usr/share/zoneinfo/${TZ}" ]; then
    ln -snf "/usr/share/zoneinfo/${TZ}" /etc/localtime
    echo "${TZ}" > /etc/timezone
fi

CRON_SCHEDULE="${CRON_SCHEDULE:-*/20 * * * *}"
RUN_ON_START="${RUN_ON_START:-false}"

ARGS=("run")

if [ -n "${LAT:-}" ] || [ -n "${LON:-}" ]; then
    if [ -z "${LAT:-}" ] || [ -z "${LON:-}" ]; then
        echo "[ENTRYPOINT] 错误：LAT 和 LON 必须同时设置。" >&2
        exit 2
    fi
    ARGS+=("--lat" "${LAT}" "--lon" "${LON}")
    if [ -n "${GL:-}" ]; then
        ARGS+=("--gl" "${GL}")
    fi
    if [ -n "${HL:-}" ]; then
        ARGS+=("--hl" "${HL}")
    fi
elif [ -n "${REGION:-}" ]; then
    ARGS+=("--region" "${REGION}")
else
    echo "[ENTRYPOINT] 错误：请设置 REGION（如 JP-Tokyo），或同时设置 LAT 和 LON。" >&2
    exit 2
fi

if [ -n "${IP_VERSION:-}" ]; then
    ARGS+=("--ip-version" "${IP_VERSION}")
fi

if [ -n "${BIND:-}" ]; then
    ARGS+=("--bind" "${BIND}")
fi

if [ -n "${ACTIONS:-}" ] && [ "${ACTIONS}" != "0" ]; then
    ARGS+=("--actions" "${ACTIONS}")
fi

if [ "${NO_PROBE:-false}" = "true" ]; then
    ARGS+=("--no-probe")
fi

if [ "${NO_MAINTAIN:-false}" = "true" ]; then
    ARGS+=("--no-maintain")
fi

if [ -n "${EXTRA_ARGS:-}" ]; then
    # shellcheck disable=SC2206
    EXTRA_ARR=(${EXTRA_ARGS})
    ARGS+=("${EXTRA_ARR[@]}")
fi

# 生成固定运行脚本，避免 crontab 丢失环境变量或特殊字符转义出错
RUNNER="/usr/local/bin/run-reanchor.sh"
{
    echo "#!/usr/bin/env bash"
    echo "set -euo pipefail"
    printf "export REANCHOR_HOME=%q\n" "${REANCHOR_HOME}"
    printf "export PYTHONUNBUFFERED=1\n"
    if [ -n "${TZ:-}" ]; then
        printf "export TZ=%q\n" "${TZ}"
    fi
    printf "exec %q %q" "${PYTHON_BIN}" "${APP_SCRIPT}"
    for arg in "${ARGS[@]}"; do
        printf " %q" "${arg}"
    done
    echo
} > "${RUNNER}"
chmod +x "${RUNNER}"

echo "[ENTRYPOINT] 启动定时模式"
echo "[ENTRYPOINT] 时区: ${TZ:-UTC} | 计划: ${CRON_SCHEDULE} | 状态目录: ${REANCHOR_HOME}"
echo "[ENTRYPOINT] 执行命令: ${PYTHON_BIN} ${APP_SCRIPT} ${ARGS[*]}"

# 可选：容器启动时立刻跑一轮（避免干等第一个 cron 周期）
if [ "${RUN_ON_START}" = "true" ]; then
    echo "[ENTRYPOINT] RUN_ON_START=true，立即执行首轮任务..."
    # 以非 TTY 方式通过管道输出，确保 reanchor.py 的保养模式判断与后台运行一致
    /usr/bin/flock -n /tmp/reanchor.lock "${RUNNER}" 2>&1 | cat || true
fi

# 注册 crontab，使用 flock 防止上一轮未结束时重复启动，日志转发到容器标准输出
CRON_FILE="/etc/cron.d/ip-reanchor"
{
    echo "SHELL=/bin/bash"
    echo "PATH=/app/.venv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    echo "${CRON_SCHEDULE} root /usr/bin/flock -n /tmp/reanchor.lock ${RUNNER} >> /proc/1/fd/1 2>&1"
    echo ""
} > "${CRON_FILE}"
chmod 0644 "${CRON_FILE}"

echo "[ENTRYPOINT] cron 已就绪，等待定时触发..."
exec cron -f
