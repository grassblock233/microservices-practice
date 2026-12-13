#!/usr/bin/env bash
set -euo pipefail
set +x
umask 077
cd "$(dirname "$0")/.."

fail() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
pause() { read -rp '请在另一终端完成上述操作，确认就绪后按回车继续：' || fail '输入中断'; }
for tool in docker curl jq; do command -v "$tool" >/dev/null || fail "缺少 $tool"; done
if [[ ${DOCKER_SUDO:-0} == 1 ]]; then
  docker() { sudo docker "$@"; }
fi
base=${GATEWAY_URL:-http://localhost:${GATEWAY_PORT:-8080}}
base=${base%/}
run="week12-$(date +%Y%m%d-%H%M%S)-$$"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

instances() {
  docker compose ps --status running -q order-service > "$tmp/ids"
  mapfile -t ids < "$tmp/ids"
  printf '运行中：%s\n' "${ids[@]}"
  [[ ${#ids[@]} == "$1" ]] || fail "需要 $1 个运行中的订单实例"
}

request() {
  local path=$1
  shift
  curl -q -sS --connect-timeout 3 --max-time 10 -o "$tmp/body" -w '%{http_code}' "$base$path" "$@"
}

create() {
  local key=$1 status
  jq -n --argjson dish "$dish" --arg remark "$run-$key" '{userId:"student-1", merchantId:10,
    items:[{dishId:$dish,quantity:1}], deliveryAddress:"第12周扩容实验", remark:$remark}' > "$tmp/order"
  printf '提交一次：remark=%s-%s\n' "$run" "$key"
  status=$(request /api/orders "${auth[@]}" -H 'Content-Type: application/json' --data-binary "@$tmp/order") || fail '下单结果未知，先核对库存及订单，勿直接重试'
  [[ $status == 201 ]] || fail "下单 HTTP $status，先核对订单和库存，勿直接重试"
  jq -e '{orderNo,totalAmount} | select((.orderNo | strings | test("^[0-9a-f-]{36}$")) and (.totalAmount | type == "number"))' "$tmp/body" > "$tmp/$key" || fail '已下单但返回字段异常，请人工核对'
  printf '已创建 %s：%s\n' "$key" "$(jq -c . "$tmp/$key")"
}

check() {
  local key=$1 deadline=$2 status id
  id=$(jq -er .orderNo "$tmp/$key")
  while (( SECONDS < deadline )); do
    status=$(request "/api/orders/$id" "${auth[@]}") || status=000
    case $status in
      200)
        jq -ec --slurpfile saved "$tmp/$key" --arg remark "$run-$key" --argjson dish "$dish" '
          select(.orderNo == $saved[0].orderNo and .totalAmount == $saved[0].totalAmount
            and .remark == $remark and .userId == "student-1" and .merchantId == 10
            and (.items | length) == 1 and .items[0].dishId == $dish and .items[0].quantity == 1)
          | {orderNo,remark,userId,merchantId,totalAmount,dishId:.items[0].dishId,quantity:.items[0].quantity}' "$tmp/body" || fail "$key 详情与创建记录不符"
        return 0 ;;
      000|5??) printf '等待网关刷新：GET %s HTTP %s，2 秒后重试\n' "$key" "$status"; sleep 2 ;;
      *) fail "查询 $key HTTP $status" ;;
    esac
  done
  fail "等待 $key 超时"
}

printf '阶段 1：单实例，网关 %s，实验 %s\n' "$base" "$run"
instances 1
first=${ids[0]}
printf '原容器 A=%s\n' "$first"
read -rsp 'student1 密码：' password
printf '\n'
printf '%s' "$password" | jq -Rs '{username:"student1",password:.}' > "$tmp/login"
unset password
[[ $(request /api/auth/login -H 'Content-Type: application/json' --data-binary "@$tmp/login") == 200 ]] || fail '登录失败，请检查网关和账号'
jq -er 'select(.role=="STUDENT") | .token | strings | select(test("^[A-Za-z0-9_.-]+$")) | "Authorization: Bearer \(.)"' "$tmp/body" > "$tmp/header" || fail '登录响应异常'
auth=(-H "@$tmp/header")
[[ $(request '/api/dishes?merchantId=10' "${auth[@]}") == 200 ]] || fail '菜单查询失败'
dish=$(jq -er '[.[] | select(.merchantId==10 and .status=="ON_SALE" and .stock>=2)] | first | .id | numbers' "$tmp/body") || fail '没有库存至少为 2 的在售菜品'
create O1
check O1 $((SECONDS+90))

echo '阶段 2：docker compose up -d --no-deps --scale order-service=2 order-service；检查 Nacos 两个健康实例'
pause
instances 2
if [[ ${ids[0]} == "$first" ]]; then second=${ids[1]}
elif [[ ${ids[1]} == "$first" ]]; then second=${ids[0]}
else fail '原容器已被替换'; fi
printf '新增容器 B=%s\n' "$second"
marker="event=order_queried orderNo=$(jq -r .orderNo "$tmp/O1")"
since=$(date -u +%Y-%m-%dT%H:%M:%S.%NZ)
deadline=$((SECONDS+90))
attempt=0
while :; do
  (( SECONDS < deadline )) || fail '未观察到两个实例均查询 O1，请检查注册、路由和镜像日志'
  attempt=$((attempt+1))
  check O1 "$deadline" > "$tmp/detail"
  sleep 1
  hits=0
  for id in "$first" "$second"; do
    docker logs --since "$since" --timestamps "$id" > "$tmp/log" 2>&1 || fail '读取容器日志失败'
    if line=$(grep -F -m1 "$marker" "$tmp/log"); then
      hits=$((hits+1))
      printf '%s %s\n' "${id:0:12}" "$line" >> "$tmp/proof"
    fi
  done
  printf '第 %d 次查询，已命中 %d/2 个实例\n' "$attempt" "$hits"
  if (( attempt >= 2 && hits == 2 )); then break; fi
  : > "$tmp/proof"
done
cat "$tmp/detail" "$tmp/proof"

printf '阶段 3：docker stop %s\n等待网关刷新，仅保留 B。\n' "$first"
pause
instances 1
[[ ${ids[0]} == "$second" && $(docker inspect -f '{{.State.Status}}' "$first") == exited ]] || fail '请确认 A 已停止且 B 在运行'
check O1 $((SECONDS+90))
create O2
[[ $(jq -r .orderNo "$tmp/O1") != "$(jq -r .orderNo "$tmp/O2")" ]] || fail '两个订单号相同'
check O2 $((SECONDS+90))

printf '阶段 4：docker start %s\n等待 Nacos 恢复两个健康实例。\n' "$first"
pause
instances 2
for id in "${ids[@]}"; do [[ $id == "$first" || $id == "$second" ]] || fail '恢复的容器不匹配'; done
echo 'docker compose up -d --no-deps --scale order-service=1 order-service；等待缩容完成'
pause
instances 1
check O1 $((SECONDS+90))
check O2 $((SECONDS+90))
printf 'PASS %s：双实例命中、停机后读写、缩容后两笔订单核对通过\n' "$run"
