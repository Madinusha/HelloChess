# MetricsQL-запросы для vmui (SLI / SLO / SLA)

Запуск vmui:

```
kubectl port-forward -n monitoring svc/vm-single-victoria-metrics-single-server 8428:8428
# -> http://localhost:8428/vmui
```

Операционные заметки для скринкаста:

- port-forward приложения удобнее поднимать на свободный порт, например
  `kubectl port-forward svc/hellochess 18080:8080` (8080 на хосте может быть занят локальным приложением);
- `kubectl port-forward` привязывается к конкретному поду: после `kubectl delete pod` (демо TBSLO)
  port-forward надо перезапустить — иначе пробер стучится в пустоту и SLI-метрики замолкают;
- после каждого переключения ждать 1–2 минуты: окно 5m усредняет, падение и восстановление
  проявляются постепенно.

Все `sli:*`-метрики считает vmalert (правила в `sli-rules.yaml`) — в vmui их можно просто строить.
Несколько выражений в одном графике вводятся с новой строки (каждое — со своим legend).

## SLI 1 — Доступность HTTP API (RBSLO)

```
sli:http_availability_ratio:5m            # legend: SLI availability (5m)
0.99                                      # legend: SLO 99%
```

Сырьё (для наглядности «откуда берётся»):

```
sum(rate(http_server_requests_seconds_count{application="HelloChess",uri=~"/api/.*",status=~"2.."}[5m]))    # good
sum(rate(http_server_requests_seconds_count{application="HelloChess",uri=~"/api/.*",status=~"[2-5].."}[5m]))  # total
```

## SLI 2 — Доля быстрых запросов < 500мс (RBSLO)

```
sli:http_latency_ratio:5m                 # legend: SLI latency<500ms (5m)
0.99                                      # legend: SLO 99%
```

p95 задержки API:

```
histogram_quantile(0.95, sum(rate(http_server_requests_seconds_bucket{application="HelloChess",uri=~"/api/.*"}[5m])) by (le))   # legend: p95
0.5                                       # legend: порог 500мс
```

## SLI 3 — Успешность аутентификации (RBSLO, бизнес-метрика)

```
sli:auth_success_ratio:5m                 # legend: SLI auth success (5m)
0.95                                      # legend: SLO 95%
```

Сырьё:

```
sum(rate(chess_logins_total{application="HelloChess",result="success"}[5m]))   # success
sum(rate(chess_logins_total{application="HelloChess",result="failure"}[5m]))   # failure
```

## SLI 4 — Доступность инстанса (TBSLO, «хорошие» минуты)

Для скринкаста удобнее агрегированный запрос — одна линия на все поды, с явным провалом при пересоздании:

```
avg(avg_over_time(up{pod=~"hellochess-app-.*"}[5m]))    # legend: SLI up (5m), один график на все поды
0.999                                                   # legend: SLO 99.9%
```

Per-pod вариант (sli:instance_up_ratio:5m размечен лейблом pod: при `kubectl delete pod`
старая линия обрывается, новая начинается — выглядят как «продолжение»):

```
sli:instance_up_ratio:5m                  # legend: SLI up (5m), per pod
0.999                                     # legend: SLO 99.9%
```

Сырьё:

```
up{pod=~"hellochess-app-.*"}
```

## Error budget — скорость выгорания

```
sli:error_budget_burn:http_availability:5m    # legend: burn availability
sli:error_budget_burn:http_latency:5m         # legend: burn latency
sli:error_budget_burn:auth_success:5m         # legend: burn auth
sli:error_budget_burn:instance_up:5m          # legend: burn up
1                                             # legend: план расхода
14.4                                          # legend: fast-burn порог
```

Интерпретация: 1.0 — бюджет расходуется ровно по плану, > 14.4 при окне 5м — «быстрое»
выгорание (алерт `SLOBurnRateFast`), т.е. при таком темпе месячный бюджет кончится за ~2 часа.

## SLA-вид — «выполнится ли SLO за месяц, если так продолжится»

```
sli:http_availability_ratio:1h             # legend: availability (1h)
sli:http_latency_ratio:1h                  # legend: latency (1h)
sli:auth_success_ratio:1h                  # legend: auth (1h)
sli:instance_up_ratio:1h                   # legend: up (1h)
0.99                                       # legend: порог 99%
0.95                                       # legend: порог 95% (auth)
```

Пока данных меньше окна SLO (30д), окна 5м/1ч используются как демонстрационные —
это стандартная практика multi-window burn rate (короткое окно для быстрой реакции,
длинное — для итоговой оценки SLA).

## Управление chaos-эндпоинтом (для скринкаста)

PowerShell (irm — Invoke-RestMethod):

```
irm -Method Post "http://localhost:18080/api/chaos/config?delayMs=2000&fail=false"   # задержка 2с
irm -Method Post "http://localhost:18080/api/chaos/config?delayMs=0&fail=true"       # synthetic 500
irm -Method Post "http://localhost:18080/api/chaos/config?delayMs=0&fail=false"      # вернуть норму
irm "http://localhost:18080/api/chaos/probe"                                         # проверить: ok = норма
```

bash / Git Bash:

```
curl -X POST "http://localhost:18080/api/chaos/config?delayMs=2000&fail=false"   # задержка 2с
curl -X POST "http://localhost:18080/api/chaos/config?delayMs=0&fail=true"       # synthetic 500
curl -X POST "http://localhost:18080/api/chaos/config?delayMs=0&fail=false"      # вернуть норму
```

## Пробер

```
.\prober\prober.ps1 -BaseUrl http://localhost:18080 -Mode normal
.\prober\prober.ps1 -BaseUrl http://localhost:18080 -Mode attack
```
