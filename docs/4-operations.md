# Ticketmaster: эксплуатация

В dev и prod работает один сервис `ticket-service`. Для сценария S2 измеряем доступность и задержку `getSeats` на входном шлюзе. Нагрузка и SLO взяты из [архитектуры](2-architecture.md), состав кластеров и размеры томов из [описания платформы](3-platform.md).

## Управление трафиком

Gateway `ticket-service-gateway` выбирает поды шлюза по метке `istio: ingressgateway` и принимает HTTPS на порту 443. В prod используется адрес `tickets.example.test` из [OpenAPI](../api/ticket-service.openapi.yaml), в dev `dev.tickets.example.test`. До синхронизации в каждом кластере нужен TLS-секрет `tickets-tls` в пространстве `istio-ingress` с сертификатом для своего адреса. Закрытый ключ в Git не хранится.

VirtualService `ticket-service` привязан к этому Gateway. По методу и пути он направляет запросы в `ticket-service-<env>-ticket-service` на порт 8080. Маршруты заданы в [values.yaml](../deploy/ticket-service/values.yaml), общий шаблон в [istio.yaml.tpl](../deploy/ticket-service/templates/istio.yaml.tpl).

Бюджеты, идемпотентность и условия повторов взяты из [BUDGET](2-architecture.md#budget) и [CONTRACTS](2-architecture.md#contracts). Во всех синхронных вызовах одна попытка, поэтому в каждом маршруте `retries.attempts: 0`. Повторы H и D выполняются отдельными запросами или следующими проходами, дублировать их в Istio и клиенте не нужно.

MAPPING: синхронные вызовы через mesh

| Связь | Операция и идемпотентность                                    | Бюджет, таймаут, попытки и пауза                    | Ресурс и маршрут                     | timeout  | retries       |
| ----- | ------------------------------------------------------------- | --------------------------------------------------- | ------------------------------------ | -------- | ------------- |
| 1a    | `listEvents`, идемпотентна, чтение                            | S1: 700 мс, таймаут 700 мс, 1 попытка, пауза 0      | `ticket-service` / `listEvents`      | `700ms`  | `attempts: 0` |
| 1b    | `getEvent`, идемпотентна, чтение                              | S1: 700 мс, таймаут 700 мс, 1 попытка, пауза 0      | `ticket-service` / `getEvent`        | `700ms`  | `attempts: 0` |
| 1c    | `getSeats`, идемпотентна, чтение                              | S2: 800 мс, таймаут 800 мс, 1 попытка, пауза 0      | `ticket-service` / `getSeats`        | `800ms`  | `attempts: 0` |
| 1d    | `createOrder`, идемпотентна по `buyer_id` и `Idempotency-Key` | S3a: 2 000 мс, таймаут 2 000 мс, 1 попытка, пауза 0 | `ticket-service` / `createOrder`     | `2000ms` | `attempts: 0` |
| 1e    | `listOrders`, идемпотентна, чтение                            | S4: 700 мс, таймаут 700 мс, 1 попытка, пауза 0      | `ticket-service` / `listOrders`      | `700ms`  | `attempts: 0` |
| 1f    | `downloadTicket`, идемпотентна, чтение с прежним кодом        | S4: 700 мс, таймаут 700 мс, 1 попытка, пауза 0      | `ticket-service` / `downloadTicket`  | `700ms`  | `attempts: 0` |
| 1g    | `saveEvent`, идемпотентна по UUID и полному состоянию         | M: 2 000 мс, таймаут 2 000 мс, 1 попытка, пауза 0   | `ticket-service` / `saveEvent`       | `2000ms` | `attempts: 0` |
| 1h    | `publishEvent`, идемпотентна, конечное состояние              | M: 2 000 мс, таймаут 2 000 мс, 1 попытка, пауза 0   | `ticket-service` / `publishEvent`    | `2000ms` | `attempts: 0` |
| 4     | `paymentCallback`, идемпотентна по `order_id` и `payment_id`  | S3b: 2 000 мс, таймаут 2 000 мс, 1 попытка, пауза 0 | `ticket-service` / `paymentCallback` | `2000ms` | `attempts: 0` |

Вне mesh:

- Связи 1 и 4. Клиент и провайдер задают таймаут с запасом на сеть. В пределах серверного бюджета повторов нет. При повторной доставке callback провайдер заново подписывает запрос.
- Связь 2. Сервис ограничивает время работы с PostgreSQL через SQL deadline, `statement_timeout` и `lock_timeout`. После ошибки D возможна новая операция или следующий проход фонового цикла.
- Связь 3. HTTPS-клиент `ticket-service` отводит 1 100 мс на `createPayment` и 2 000 мс на `getPayment` или `refundPayment`. В каждом бюджете одна попытка. После ошибки H повтор возможен отдельным запросом.

POOL: DestinationRule `ticket-service`

| Поле                                                  | Значение        | Влияние на запросы при нагрузке или отказе                                                                                                                                                                         |
| ----------------------------------------------------- | --------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `trafficPolicy.loadBalancer.simple`                   | `LEAST_REQUEST` | При равных весах шлюз сравнивает две случайные реплики и выбирает ту, у которой меньше активных запросов                                                                                                           |
| `trafficPolicy.connectionPool.tcp.maxConnections`     | `100`           | Лимит действует на каждый прокси шлюза отдельно. Если свободных соединений нет, запрос ждёт в очереди. При переполнении очереди прокси возвращает 503. Лимит нужно проверить на пике 1 425 RPS                     |
| `trafficPolicy.outlierDetection.consecutive5xxErrors` | `5`             | После пяти 5xx подряд прокси может исключить реплику. Первый срок исключения от 30 с, при повторных сбоях он растёт. Интервал проверки 10 с, предел исключения 50% пула. В dev единственную реплику заменить нечем |

## Доставка через Argo CD

Манифесты лежат в [deploy/argocd](../deploy/argocd). Репозиторий `https://github.com/ik4rd/ticketmaster.git`, ревизия `main` для обоих окружений, различий в ревизии нет. Кластеры обозначены именами `dev` и `prod`. Во всех AppProject в `sourceRepos` указан только этот репозиторий.

Приложения `ticket-service-dev` и `ticket-service-prod` ставят общий чарт `deploy/ticket-service` с `values-dev.yaml` и `values-prod.yaml`. Оба создают пространство `tickets` с меткой `istio-injection: enabled`, чтобы sidecar Istio появился у подов приложения.

В dev нужна воспроизводимая среда для проверки изменений. Автосинхронизация удаляет исчезнувшие из Git ресурсы (`prune`) и отменяет ручные правки (`selfHeal`). В prod оператор проверяет diff и вручную запускает синхронизацию, отдельно подтверждая удаление. Так ошибочное удаление из Git не прерывает продажи, а срочное исправление в кластере сохраняется до сверки с Git.

В prod `ignoreDifferences` исключает `/spec/replicas` Deployment из сравнения, а `RespectIgnoreDifferences=true` сохраняет текущее число реплик при синхронизации. При первом создании чарт задаёт 12 реплик, затем HPA меняет их число от 12 до 15. В dev HPA выключен, работает одна реплика.

`monitoring-dev` и `monitoring-prod` ставят kustomize-сборку `monitoring/` в пространство `monitoring`. В неё входят ServiceMonitor, PodMonitor и PrometheusRule. Файлы правил не применяются как обычные манифесты Kubernetes: правила лежат в `spec` ресурсов PrometheusRule, оператор Prometheus загружает их сам.

`gateway-telemetry-dev` и `gateway-telemetry-prod` доставляют [Telemetry](../deploy/istio/telemetry.yaml) в `istio-ingress`.

У каждого AppProject один кластер и одно пространство имён. Проекты `tickets-*` разрешают Deployment, Service, ServiceAccount, Gateway, VirtualService, DestinationRule и PeerAuthentication в `tickets`. Только `tickets-prod` разрешает HorizontalPodAutoscaler и PodDisruptionBudget. Из кластерных ресурсов нужен только Namespace `tickets`. Проекты `monitoring-*` разрешают ServiceMonitor, PodMonitor и PrometheusRule в `monitoring`, а `gateway-telemetry-*` только Telemetry в `istio-ingress`.

## Сбор метрик

Все ресурсы сбора лежат в [monitoring/scrape](../monitoring/scrape) в пространстве `monitoring` и имеют метку `release: kube-prometheus-stack`. Prometheus из kube-prometheus-stack выбирает ServiceMonitor и PodMonitor по этой метке. Селекторы внутри мониторов указывают пространства источников: `tickets` для приложения и его sidecar, `istio-ingress` для шлюза. Prometheus находит Service и поды по меткам Kubernetes, получает адреса через service discovery и забирает метрики по указанным портам и путям.

SCRAPE: источники метрик

| Источник                                              | Вид и имя ресурса сбора           | Селектор                                                         | Порт                      | Путь                | interval |
| ----------------------------------------------------- | --------------------------------- | ---------------------------------------------------------------- | ------------------------- | ------------------- | -------- |
| `istio-ingressgateway`, метрики шлюза                 | PodMonitor `gateway-proxy`        | `app: istio-ingressgateway`, пространство `istio-ingress`        | `http-envoy-prom` (15090) | `/stats/prometheus` | `15s`    |
| `ticket-service`, метрики приложения и фоновых циклов | ServiceMonitor `ticket-service`   | `app.kubernetes.io/name: ticket-service`, пространство `tickets` | `metrics` (9090)          | `/metrics`          | `15s`    |
| `ticket-service`, метрики прокси Istio                | PodMonitor `ticket-service-proxy` | `app.kubernetes.io/name: ticket-service`, пространство `tickets` | `http-envoy-prom` (15090) | `/stats/prometheus` | `15s`    |

Порт `http-envoy-prom` имеет номер 15090 и отдаёт только метрики Envoy. Merged-порт 15020 не собирается, поэтому ряды Envoy и приложения не дублируются. Метрики приложения на 9090 и метрики sidecar на 15090 разделены по портам.

Интервал 15 с. Самое короткое окно `rate` в правилах равно 5m, в него попадает 20 отсчётов, это больше четырёх. Интервал 30 с дал бы 10 отсчётов, 60 с дал бы 5, но 15 с оставляет запас на пропущенный сбор.

PeerAuthentication `default` задаёт `STRICT` для пространства `tickets`. Политика `ticket-service-metrics` выбирает поды приложения по имени и релизу, наследует `STRICT` и отключает mTLS только на порту 9090. Поэтому Prometheus вне mesh читает `/metrics` без клиентского сертификата. На 8080 соединение от шлюза защищено mTLS. Порт 15090 не перехватывается sidecar, метрики Envoy доступны по HTTP.

По проекту `ticket-service` отдаёт на `/metrics` и метрики фоновых циклов Q11 и Q12. Отдельных обработчиков очередей нет. Чарт объявляет порт 9090, реализация HTTP-обработчика и метрик M1 в ДЗ не входит.

## SLI и бюджет ошибок

Выбран сценарий S2 `getSeats`, одна операция `GET /events/{event_id}/seats`. Для неё в ДЗ#2 есть SLO доступности A1 и задержки L2. Источник метрик - входной шлюз, как требует задание. В METRICS ДЗ#2 для M1 указано приложение, поэтому это замена источника: правила используют `istio_requests_total` и `istio_request_duration_milliseconds_bucket` шлюза.

Telemetry `ticket-scenario` на подах шлюза ставит `scenario="S2"` для `GET /events/{event_id}/seats`, для остальных запросов `other`. Метки добавляются к `REQUEST_COUNT` и `REQUEST_DURATION`. Для минутных проб зарезервировано мероприятие `00000000-0000-4000-8000-000000000001`. Пробы должны запрашивать места именно этого мероприятия. Шлюз помечает их `synthetic="true"`, оба SLI их исключают. Сам UUID в метки не попадает.

Правила выбирают `reporter="source"`, `source_workload="istio-ingressgateway"`, `source_workload_namespace="istio-ingress"` и `scenario="S2"`. Метки назначения не нужны: шлюз может вернуть 503 ещё до выбора реплики. Ответы `400`, `401` и `404` исключены из обоих расчётов по CONTRACTS. Успех `getSeats` по OpenAPI только один, `200`. Перегрузка, таймаут и обрыв соединения расходуют бюджет.

Для задержки числитель считает ответы `200` до 500 мс включительно, знаменатель использует бакет `+Inf`. В стандартной гистограмме нет порога SLO 800 мс. Ближайшая меньшая граница равна 500 мс, поэтому ответы от 501 до 800 мс тоже расходуют бюджет. Границы не менялись. Правила принимают обе записи одной границы: `500` и `500.0`.

Если идут только ошибки и ряда `200` ещё нет, `or vector(0)` даёт ноль хороших запросов. Если запросов вообще нет, фильтр `> 0` убирает нулевой знаменатель. В таком окне нет значения SLI и алерт не срабатывает.

SLI: доступность и задержка S2

| НФТ из ДЗ#1                                                                 | SLO и окно                 | Бюджет ошибок                | Ряд и файл правил                                                 | Бакет      | Алерт                           | Окна и порог алерта  | severity |
| --------------------------------------------------------------------------- | -------------------------- | ---------------------------- | ----------------------------------------------------------------- | ---------- | ------------------------------- | -------------------- | -------- |
| A1. 99,9% за месяц для основного сценария, включая работы и сбои провайдера | >=99,9% за 30 суток        | 0,1%, 129 600 из 129 600 000 | `scenario:s2_availability:ratio_30d`, `monitoring/rules/slo.yaml` | -          | `S2AvailabilityErrorBudgetBurn` | `1h` и `5m`, `14.4x` | `page`   |
| L2. S2: p99 <=800 мс                                                        | >=99% <=800 мс за 30 суток | 1%, 1 296 000 из 129 600 000 | `scenario:s2_latency:ratio_30d`, `monitoring/rules/slo.yaml`      | `le="500"` | `S2LatencyErrorBudgetBurn`      | `1h` и `5m`, `14.4x` | `page`   |

Правила записи лежат в [slo.yaml](../monitoring/rules/slo.yaml). Группа `ticketmaster-s2-slo` считает доли за 30 суток с интервалом 5m. Группа `ticketmaster-s2-burn` считает burn rate за 1h и 5m с интервалом 1m.

В [prod](../infra/platform/monitoring-values-prod.yaml) срок хранения увеличен с 15 до 35 суток. У каждой реплики Prometheus свой том 100 ГиБ, обе хранят полный набор рядов. Для оценки берём 100 000 активных рядов на реплику, включая метрики платформы, 15 с между сборами и 2 байта на отсчёт. За 35 суток получаем `100 000 * 35 * 86 400 / 15 * 2 = 40 320 000 000` байт, около 37,6 ГиБ. На индекс, WAL, уплотнение блоков и рост остаётся около 62,4 ГиБ. Число рядов расчётное. После запуска его нужно сверить с `prometheus_tsdb_head_series`, а расход места с фактическим ростом тома. В dev хранение 2 суток. Полное окно доступно только в prod после 30 суток сбора.

## Оповещения

Для каждого SLO один алерт на скорость расходования бюджета. Порог 14.4x выбран для окна 30 суток: при такой скорости бюджет заканчивается примерно за 50 часов, за час сгорает около 2% месячного бюджета. Алерт требует превышения одновременно в длинном окне 1h и коротком 5m, чтобы не срабатывать на короткий всплеск. Burn rate равен доле ошибок, делённой на бюджет: 0,001 для доступности и 0,01 для задержки. В правилах порог записан как 14.4 для обоих SLO.

Правила лежат в [alerts.yaml](../monitoring/rules/alerts.yaml). У `S2AvailabilityErrorBudgetBurn` и `S2LatencyErrorBudgetBurn` стоит `severity: page`, в summary и description названы сценарий S2 и показатель. Prometheus Operator выбирает оба PrometheusRule по метке `release: kube-prometheus-stack`, записывает группы правил в конфигурацию Prometheus, Prometheus считает recording rules и передаёт срабатывания в Alertmanager.

## Локальная проверка

Из корня репозитория:

```sh
./scripts/check-operations.sh
```

Нужны Bash, `curl`, `tar`, инструменты из списка ниже в `PATH` и доступ к сети. [Скрипт](../scripts/check-operations.sh) проверяет манифесты Argo CD, Telemetry и результат `kubectl kustomize monitoring`. Из каждого PrometheusRule он извлекает `spec` для `promtool check rules`. Затем `promtool test rules` проверяет [сценарии](../scripts/test-rules.yaml) полного отказа, медленных ответов, восстановления и отсутствия трафика.

Общая часть [check-platform.sh](../scripts/check-platform.sh) запускает `helm lint` и `helm template` для приложения в dev и prod, `tofu init -backend=false` и `tofu validate` для копии `infra/platform`. Затем проверяет чарты Istio 1.24.2 и kube-prometheus-stack 67.8.0. Для `base` и `istiod` настройки одинаковы, их проверяем один раз. Для шлюза и мониторинга проверяем оба набора значений. Ruby сверяет маршруты с OpenAPI, таймауты, повторы, права AppProject, mTLS, порты и селекторы.

Все манифесты, включая вывод Helm с CRD, проходят `kubeconform -strict`. Источники схем: `yannh/kubernetes-json-schema` для Kubernetes 1.30.0, OpenAPI v3 из `kubernetes/kubernetes` версии `v1.30.0` для самого `CustomResourceDefinition` и `datreeio/CRDs-catalog` для пользовательских ресурсов.

Проверено с Helm 3.16.4 и 4.3.3, kubeconform 0.8.0, kubectl 1.37.1 с kustomize v5.8.1, OpenTofu 1.13.11, провайдером Helm 3.3.0, promtool 3.17.0 и Ruby 2.6.10.

Ограничения проверки:

- Индекс чартов Istio отдаёт HTTP 403 в этой сети. Скрипт берёт чарты Istio 1.24.2 из архива релиза GitHub.
- Helm 4 отвергает схему values шлюза Istio 1.24.2. Только для этого чарта в Helm 4 используется `--skip-schema-validation`. В Helm 3 проверка values включена.
- `infra/terraform` не менялся, его проверка из ДЗ#3 остаётся прежней.
- Кластер не запускается, `apply` не выполняется. Проверки не подтверждают наличие сертификата, фактический сбор метрик и доставку уведомлений.
