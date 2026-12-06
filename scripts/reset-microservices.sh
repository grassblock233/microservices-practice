#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'HELP'
用法：bash scripts/reset-microservices.sh [--yes] [--dry-run]

停止网关和四个业务服务，删除四个数据库及 RabbitMQ 的容器和数据卷，再启动并恢复初始示例数据。
所有业务数据、RabbitMQ 积压消息、死信及手动创建的账号和配置都会丢失。
保留 Nacos 数据及管理员账号、旧单体数据库和其他 Compose 项目的数据。
默认交互确认；从任意目录执行均使用本仓库的 compose.yaml 和 .env。
可通过 COMPOSE_PROJECT_NAME 指定项目名，与启动服务时保持一致。

  --yes, -y   跳过交互确认（用于明确授权的自动化）
  --dry-run   仅显示目标数据卷，不停止服务或删除数据
  --help, -h  显示帮助

Docker 需要 root 权限时，请使用 sudo bash scripts/reset-microservices.sh。
HELP
}

confirmed=false
dry_run=false
for argument in "$@"; do
  case "$argument" in
    --yes|-y) confirmed=true ;;
    --dry-run) dry_run=true ;;
    --help|-h) usage; exit 0 ;;
    *) echo "未知参数：$argument" >&2; usage >&2; exit 1 ;;
  esac
done

for command in docker python3; do
  command -v "$command" >/dev/null || { echo "缺少命令：$command" >&2; exit 1; }
done

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd -- "$repo_root"
compose=(docker compose --project-directory "$repo_root" -f "$repo_root/compose.yaml")

# 在任何修改之前验证配置与初始化脚本；不输出含数据库密码的完整 Compose 配置。
"${compose[@]}" version >/dev/null
for service in user dish order notification; do
  [[ -f "scripts/init-sql/$service/init.sql" ]] || {
    echo "缺少初始化脚本：scripts/init-sql/$service/init.sql" >&2
    exit 1
  }
done
volume_names=$("${compose[@]}" config --format json | python3 -c '
import json, sys
config = json.load(sys.stdin)
volumes = config["volumes"]
services = config["services"]
project = config["name"]
expected = [(s + "-db", s + "-data", "/var/lib/mysql")
            for s in ("user", "dish", "order", "notification")]
expected.append(("rabbitmq", "rabbit-data", "/var/lib/rabbitmq"))
targets = []
for service, key, path in expected:
    volume = volumes.get(key)
    if not volume or not volume.get("name"):
        sys.exit("缺少目标数据卷：" + key)
    if volume.get("external"):
        sys.exit("拒绝删除外部数据卷：" + key)
    name = volume["name"]
    if name in ("mysql-data", project + "_mysql-data", "campus-takeaway_mysql-data"):
        sys.exit("拒绝删除旧单体数据库卷：" + name)
    if any(other != key and definition.get("name") == name for other, definition in volumes.items()):
        sys.exit("目标数据卷与其他 Compose 卷共用名称：" + name)
    mounts = [(owner, m.get("target")) for owner, definition in services.items()
              for m in definition.get("volumes", [])
              if m.get("type") == "volume" and m.get("source") == key]
    if mounts != [(service, path)]:
        sys.exit("数据卷挂载与预期不符或被共用：" + key)
    targets.append(name)
print(project)
print("\n".join(targets))
')
mapfile -t reset_config <<< "$volume_names"
project=${reset_config[0]}
volumes=("${reset_config[@]:1}")
volume_keys=(user-data dish-data order-data notification-data rabbit-data)

echo "警告：将永久删除四个业务数据库和 RabbitMQ 的全部数据，恢复仓库中的初始示例数据。"
echo "RabbitMQ 的积压消息、死信和手动创建的账号及配置都会丢失。"
echo "目标仓库：$repo_root"
echo "Compose 项目：$project"
printf '目标数据卷：%s\n' "${volumes[@]}"
echo "保留 Nacos 数据及管理员账号；旧单体数据库不受影响。"
if [[ "$dry_run" == true ]]; then
  echo "预览完成，未修改任何数据。"
  exit 0
fi

if [[ "$confirmed" != true ]]; then
  read -r -p '输入 RESET 确认重置，其他输入取消：' answer || answer=''
  if [[ "$answer" != RESET ]]; then
    echo "已取消，未修改任何数据。"
    exit 0
  fi
fi

# 删除前验证已存在的数据卷确实属于本项目，避免误删同名卷。
docker info >/dev/null
existing_volumes=$(docker volume ls --format '{{.Name}}')
for i in "${!volumes[@]}"; do
  volume=${volumes[i]}
  if grep -Fxq -- "$volume" <<< "$existing_volumes"; then
    owner=$(docker volume inspect --format '{{index .Labels "com.docker.compose.project"}}/{{index .Labels "com.docker.compose.volume"}}' "$volume")
    if [[ "$owner" != "$project/${volume_keys[i]}" ]]; then
      echo "拒绝删除不属于本项目的目标数据卷：$volume" >&2
      exit 1
    fi
  fi
done

# 后续失败即退出，不自动重启可能仅部分重置的服务。
trap 'echo "重置中断：请检查上方错误；业务服务可能仍处于停止状态。" >&2' ERR
echo "[1/4] 停止业务服务……"
"${compose[@]}" stop gateway-service order-service dish-service user-service notification-service
echo "[2/4] 删除数据库和 RabbitMQ 容器……"
"${compose[@]}" rm -sf user-db dish-db order-db notification-db rabbitmq
echo "[3/4] 删除业务数据卷……"
for volume in "${volumes[@]}"; do
  if grep -Fxq -- "$volume" <<< "$existing_volumes"; then
    docker volume rm "$volume"
  else
    echo "数据卷不存在，跳过：$volume"
  fi
done
echo "[4/4] 重新初始化数据库和 RabbitMQ，启动服务并等待健康检查……"
"${compose[@]}" up -d --wait
echo "重置完成。可运行 bash scripts/test/smoke-test.sh 或 bash scripts/test/message-test.sh 进行验证。"
