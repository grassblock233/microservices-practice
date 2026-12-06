#!/usr/bin/env bash
set +x  # 不跟踪后续读入的密码或令牌。
set -euo pipefail

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

[[ -t 0 && -t 1 ]] || fail '请在本机交互式终端直接运行，不要重定向输入或输出。'
for command in docker curl python3; do
  command -v "$command" >/dev/null || fail "缺少命令：$command"
done

# 不解析 Compose 或 .env，不读取 Nacos 凭据。只检查本机 Docker 中的业务容器。
context=${DOCKER_CONTEXT:-}
if [[ -n "$context" || -z "${DOCKER_HOST:-}" ]]; then
  endpoint=$(docker context inspect --format '{{.Endpoints.docker.Host}}' ${context:+"$context"}) \
    || fail '无法读取 Docker 上下文。'
else
  endpoint=$DOCKER_HOST
fi
[[ "$endpoint" == unix:///* ]] || fail '仅允许使用本机 Docker Unix socket。'

order_container() {
  local id state
  id=$(docker ps --quiet --no-trunc \
    --filter label=com.docker.compose.project=campus-takeaway \
    --filter label=com.docker.compose.service=order-service \
    --filter label=com.docker.compose.oneoff=False) || return 1
  [[ -n "$id" && "$id" != *$'\n'* ]] || {
    printf '需要恰好一个运行中的订单服务实例。\n' >&2; return 1;
  }
  state=$(docker inspect --type container --format \
    '{{.Id}} {{.State.StartedAt}} {{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}}{{range .Config.Env}}{{if eq . "NACOS_NAMESPACE=dev"}} dev{{end}}{{end}}' \
    "$id") || return 1
  [[ "$state" == *' running healthy dev' ]] || {
    printf '订单服务必须健康且运行于 dev 命名空间。\n' >&2; return 1;
  }
  printf '%s\n' "$state"
}

initial_container=$(order_container) || fail '未满足验收条件；请勿修改开关。'
port=${GATEWAY_PORT:-8080}
[[ "$port" =~ ^[0-9]{1,5}$ ]] && (( 10#$port >= 1 && 10#$port <= 65535 )) \
  || fail 'GATEWAY_PORT 必须是有效的本机端口。'
gateway="http://127.0.0.1:$port"

work_dir=$(mktemp -d)
restore_pending=0
config_location='dev / DEFAULT_GROUP / campus-takeaway.yaml'
cleanup() {
  if (( restore_pending )); then
    printf '\n未确认恢复：请在 Nacos 控制台打开 %s，将 campus.order.creation-enabled 改回 true 并发布。\n' \
      "$config_location" >&2
  fi
  rm -rf -- "$work_dir"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

http() {
  curl --disable --silent --noproxy '*' --connect-timeout 2 --max-time "$1" \
    --output "$work_dir/$2.json" --write-out '%{http_code}' "${@:3}"
}

echo '使用演示学生账号 student1 登录。'
IFS= read -rs -p '学生密码：' student_password || fail '无法从终端读取密码。'
printf '\n'
login_status=$(printf '%s' "$student_password" | python3 -c \
  'import json, sys; print(json.dumps({"username": "student1", "password": sys.stdin.read()}))' | \
  http 10 login -H 'Content-Type: application/json' --data-binary @- "$gateway/api/auth/login") \
  || fail '登录请求失败。'
unset student_password
[[ "$login_status" == 200 ]] || fail "演示学生登录失败（HTTP $login_status）。"
token=$(python3 -c 'import json, re, sys
body = json.load(sys.stdin)
token = body.get("token", "")
if body.get("role") != "STUDENT" or not re.fullmatch(r"[\w-]+\.[\w-]+\.[\w-]+", token, re.ASCII):
    sys.exit(1)
print(token)' < "$work_dir/login.json" 2>/dev/null) || fail '登录响应不是有效的学生令牌。'
# 令牌只通过 stdin 传给 curl，不放进命令行参数。
business_http() { printf 'Authorization: Bearer %s\n' "$token" | http "$@" -H @-; }

snapshot() {
  local dest=$1 status
  status=$(business_http 10 orders "$gateway/api/orders?userId=student-1") || return 1
  [[ "$status" == 200 ]] || return 1
  status=$(business_http 10 dishes "$gateway/api/dishes?merchantId=10") || return 1
  [[ "$status" == 200 ]] || return 1
  python3 - "$work_dir" "$dest" <<'PY'
import json
import sys
from pathlib import Path

path = Path(sys.argv[1])
try:
    orders = json.loads((path / 'orders.json').read_text())
    dishes = json.loads((path / 'dishes.json').read_text())
    if not isinstance(orders, list) or not isinstance(dishes, list):
        raise ValueError()
    # 最大正 Long 用作缺失菜品；若它出现在该商家的可售列表中，不发送下单请求。
    if any(dish['id'] == 9223372036854775807 for dish in dishes):
        raise ValueError()
    stock = next(dish['stock'] for dish in dishes if dish['id'] == 1)
    if type(stock) is not int or stock < 0:
        raise ValueError()
    (path / sys.argv[2]).write_text(json.dumps({'orders': orders, 'stock': stock}, sort_keys=True))
except (ValueError, KeyError, StopIteration, TypeError):
    sys.exit(1)
PY
}

same_container() {
  local current
  current=$(order_container) && [[ "$current" == "$initial_container" ]] || {
    echo 'FAIL: 订单容器 ID、启动时间或健康状态发生变化。' >&2; return 1;
  }
}

unchanged() {
  same_container || return 1
  snapshot current.json && cmp -s "$work_dir/baseline.json" "$work_dir/current.json" || {
    echo 'FAIL: 无法核对订单列表和示例菜品库存，或数据发生变化。' >&2; return 1;
  }
}

snapshot baseline.json || fail '无法记录订单和示例菜品库存，或缺失菜品编号已被占用。'
cat > "$work_dir/request.json" <<'JSON'
{"userId":"student-1","merchantId":10,"items":[{"dishId":9223372036854775807,"quantity":1}],"deliveryAddress":"配置验收（不创建订单）"}
JSON

last_status=000
check_order() {
  local expected_status=$1 expected_code=$2 budget=$3
  last_status=$(business_http "$budget" response "$gateway/api/orders" \
    -H 'Content-Type: application/json' --data-binary "@$work_dir/request.json") || return 1
  [[ "$last_status" == "$expected_status" ]] || return 1
  python3 -c 'import json, sys
sys.exit(json.load(sys.stdin).get("code") != sys.argv[1])' \
    "$expected_code" < "$work_dir/response.json" 2>/dev/null
}

wait_for_order() {
  local expected_status=$1 expected_code=$2 deadline=$((SECONDS + 60)) remaining
  while (( (remaining = deadline - SECONDS) > 0 )); do
    check_order "$expected_status" "$expected_code" "$((remaining < 5 ? remaining : 5))" && return 0
    # 成功创建并非预期，不能继续提交。
    [[ "$last_status" != 2?? ]] || break
    if (( SECONDS < deadline )); then sleep 1; fi
  done
  printf 'FAIL: 未观察到 HTTP %s / %s（最后 HTTP %s）。\n' \
    "$expected_status" "$expected_code" "${last_status:-000}" >&2
  return 1
}

same_container || exit 1
check_order 404 DISH_NOT_FOUND 10 || fail '基线未返回 HTTP 404 / DISH_NOT_FOUND；请勿进入关闭阶段。'
unchanged || exit 1
echo 'PASS 基线：HTTP 404 / DISH_NOT_FOUND。'

restore_pending=1
echo "请在 Nacos 控制台的 $config_location 将 campus.order.creation-enabled 改为 false 并发布。"
IFS= read -r -p '发布后按 Enter：' || fail '终端已中断。'
result=0
if same_container && wait_for_order 503 ORDER_CREATION_DISABLED; then
  echo 'PASS 关闭：HTTP 503 / ORDER_CREATION_DISABLED。'
else
  result=1
fi
unchanged || result=1

echo "请在 Nacos 控制台的 $config_location 将 campus.order.creation-enabled 改回 true 并发布。"
IFS= read -r -p '发布后按 Enter：' || fail '终端已中断。'
if same_container && wait_for_order 404 DISH_NOT_FOUND; then
  restore_pending=0
  echo 'PASS 恢复：HTTP 404 / DISH_NOT_FOUND。'
else
  result=1
fi
unchanged || result=1
(( result == 0 )) || fail '配置验收失败。'
echo 'PASS 三个阶段均符合预期；订单容器 ID、启动时间、订单列表和示例菜品库存均未变化。'
