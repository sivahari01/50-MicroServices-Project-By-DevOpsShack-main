#!/usr/bin/env bash
# bash check.sh        → check all six tickets
# bash check.sh 3      → check one ticket
NS=drill
ok(){ printf "  \e[32mPASS\e[0m %s\n" "$1"; }
no(){ printf "  \e[31mFAIL\e[0m %s\n" "$1"; FAIL=1; }
FAIL=0

ready(){ local d=$1 want; want=$(kubectl get deploy "$d" -n $NS -o jsonpath='{.spec.replicas}' 2>/dev/null); [ -n "$want" ] && [ "$(kubectl get deploy "$d" -n $NS -o jsonpath='{.status.readyReplicas}' 2>/dev/null)" = "$want" ]; }
call(){ kubectl run "probe-$1-$RANDOM" -n $NS --rm -i --quiet --restart=Never --image=busybox:1.36 --command -- \
          wget -qO- -T 3 "http://$1" 2>/dev/null | grep -qiE "$2"; }

t1(){ ready app1 && ok "1 app1 running (2/2)" || no "1 app1 not ready — check the image"; }
t2(){ ready app2 && ok "2 app2 running" || no "2 app2 not ready — check logs --previous"; }
t3(){ call app3 "welcome to nginx" && ok "3 app3 service answers" || no "3 app3 service gives no answer — check endpoints"; }
t4(){ call app4 "it works" && ok "4 app4 service answers" || no "4 app4 refused — check targetPort"; }
t5(){ ready app5 && ok "5 app5 running" || no "5 app5 not ready — check events"; }
t6(){ ready app6 && ok "6 app6 scheduled and running" || no "6 app6 not scheduled — check requests"; }

if [ -n "${1:-}" ]; then "t$1"; else for i in 1 2 3 4 5 6; do "t$i"; done; fi
exit $FAIL
