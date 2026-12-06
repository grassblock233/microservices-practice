#!/usr/bin/env bash
set -euo pipefail
set +x
umask 077

fail() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
for tool in curl jq; do command -v "$tool" >/dev/null || fail "缺少 $tool"; done

if [[ -z ${DEMO_STUDENT_PASSWORD:-} ]]; then
  fail '请在当前 shell 中设置并导出 DEMO_STUDENT_PASSWORD（已部署的 student1 密码）'
fi
export DEMO_STUDENT_PASSWORD
base_url=${GATEWAY_URL:-http://localhost:${GATEWAY_PORT:-8080}}
base_url=${base_url%/}
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

request() {
  local method=$1 path=$2
  shift 2
  curl -q --silent --show-error --connect-timeout 3 --max-time "${REQUEST_TIMEOUT:-10}" \
    -o "$tmp/body" -w '%{http_code}' -X "$method" "$base_url$path" "$@"
}

jq -n '{username:"student1",password:env.DEMO_STUDENT_PASSWORD}' > "$tmp/login"
unset DEMO_STUDENT_PASSWORD
status=$(request POST /api/auth/login -H 'Content-Type: application/json' --data-binary "@$tmp/login") \
  || fail '无法访问登录接口'
[[ $status == 200 ]] || fail "登录失败：HTTP $status"
jq -er 'select(.username == "student1" and .role == "STUDENT") | .token
  | select(type == "string" and test("^[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+$"))
  | "Authorization: Bearer \(.)"' "$tmp/body" > "$tmp/headers" || fail '登录响应不符合预期'
auth=(-H "@$tmp/headers")

status=$(request GET '/api/dishes?merchantId=10' "${auth[@]}") || fail '无法查询菜单'
[[ $status == 200 ]] || fail "查询菜单失败：HTTP $status"
dish_id=$(jq -er '[.[] | select(.merchantId == 10 and .status == "ON_SALE" and .stock > 0)]
  | first | .id | select(type == "number" and . > 0)' "$tmp/body") || fail '商家 10 没有可用测试菜品'

jq -n --argjson dish "$dish_id" '{userId:"student-1",merchantId:10,items:[{dishId:$dish,quantity:1}],
  deliveryAddress:"消息流程测试地址",remark:"RabbitMQ 端到端测试"}' > "$tmp/order"
status=$(request POST /api/orders "${auth[@]}" -H 'Content-Type: application/json' --data-binary "@$tmp/order") \
  || fail '下单请求异常，结果可能已提交；请检查订单和库存，勿直接重试'
[[ $status == 201 ]] || fail "下单未返回 201（HTTP $status）；若结果不明确，请先人工核对，勿直接重试"
order_no=$(jq -er '.orderNo | select(type == "string" and test("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$"))' \
  "$tmp/body") || fail '订单已创建，但响应未提供有效订单号，请人工核对'
printf 'PASS 订单已创建：%s\n' "$order_no"

deadline=$((SECONDS + 30))
while (( SECONDS < deadline )); do
  remaining=$((deadline - SECONDS))
  (( remaining > 0 )) || break
  (( remaining <= 10 )) || remaining=10
  status=$(REQUEST_TIMEOUT=$remaining request GET "/api/notifications/orders/$order_no" "${auth[@]}") \
    || fail "通知查询异常：$order_no"
  case "$status" in
    200)
      jq -e --arg order "$order_no" '.orderNo == $order and .message == "订单已创建"
        and (.eventId | type == "string" and test("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$"))' \
        "$tmp/body" >/dev/null || fail "通知内容不匹配：$order_no"
      printf 'PASS 已查到订单通知：%s\n' "$order_no"
      exit 0 ;;
    404) sleep 1 ;;
    *) fail "通知查询返回 HTTP $status：$order_no" ;;
  esac
done
fail "等待通知超时：$order_no（订单已创建，请检查生产者、队列和通知服务日志）"
