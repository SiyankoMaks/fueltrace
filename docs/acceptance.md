# Сквозная приёмка FuelTrace

Приёмка проведена 6 декабря 2026 г. на Windows x64 с Foundry 1.10.1, Solidity 0.8.39, PowerShell 7.6.9, Node.js 24.11.1, npm 11.6.2 и Microsoft Edge 158.0.4370.45. [Критерии А-01—А-06](../TZ.md#проверки-на-защите) · [Проверенный коммит в `main`](https://github.com/SiyankoMaks/fueltrace/commit/8b30b9a76671bae5e9b333ce2b9f257a7d752b21)

## Повторение запуска

При проверке клон располагался в пути с пробелами и кириллицей, а `git status --short --branch` сразу после клонирования показал чистую ветку `main`. Переключение на указанный коммит позволяет повторить запуск на проверенной версии. [Установка инструментов](../README.md#запуск-из-чистого-клона)

```powershell
git clone https://github.com/SiyankoMaks/fueltrace.git
Set-Location fueltrace
git switch --detach 8b30b9a76671bae5e9b333ce2b9f257a7d752b21
git status --short --branch
forge --version
anvil --version
cast --version
forge fmt --check
forge build
forge test
npm.cmd ci
pwsh -NoProfile -File ./script/Test-Metadata.ps1
```

В первом окне PowerShell запустите Anvil из корня клона. Конфигурация задаёт `http://127.0.0.1:8545` и ID сети `31337`.

```powershell
$fuelTraceNetwork = Get-Content -Raw config/anvil.example.json | ConvertFrom-Json
$fuelTraceRpc = [uri]$fuelTraceNetwork.rpcUrl
anvil --host $fuelTraceRpc.Host --port $fuelTraceRpc.Port --chain-id $fuelTraceNetwork.chainId --hardfork cancun --quiet
```

Во втором окне выполните команды развёртывания, затем оставьте приложение работающим. Откройте [карточки АЗС](http://127.0.0.1:4173) в Edge.

```powershell
$fuelTraceNetwork = Get-Content -Raw config/anvil.example.json | ConvertFrom-Json
cast chain-id --rpc-url $fuelTraceNetwork.rpcUrl
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\script\Deploy-Local.ps1
$fuelTraceDeployment = Get-Content -Raw deployments/local.json | ConvertFrom-Json
cast call --rpc-url $fuelTraceDeployment.rpcUrl $fuelTraceDeployment.fuelTraceRegistry 'participantRegistry()(address)'
npm.cmd run demo -- prepare
npm.cmd start
```

Оставшиеся команды выполните из корня клона в третьем окне. После каждой команды дождитесь обновления карточки. Порядок позволяет сначала проверить отказ второго рукава, затем записать корректный слив и повторить его до приёмки.

```powershell
npm.cmd run demo -- wrong-hose
npm.cmd run demo -- wrong-station
npm.cmd run demo -- repeat-unload
npm.cmd run demo -- accept
npm.cmd run demo -- happy
npm.cmd run demo -- passport
npm.cmd run demo -- mixed
npm.cmd run demo -- expiry before
npm.cmd run demo -- expiry at
npm.cmd run demo -- expiry after
npm.cmd run demo -- mixed
npm.cmd run demo -- withdraw
```

## А-01. Цепочка поставки

**Ожидалось.** В карточке АИ-95 видна связь паспорта и отгрузки с назначенным рукавом, подтверждённым сливом и приёмкой станции назначения.

**Получено.** После `accept` и `happy` карточка `STATION-01` показала для `DELIVERY-001` партию `BATCH-95-001`, паспорт `PASSPORT-001`, отсек `TRUCK-01-C1`, рукав `HOSE-01`, слив `UNLOAD-001` и резервуар `TANK-01`. В истории пять событий в порядке регистрации паспорта, отгрузки, слива, приёмки и публикации. Адреса подписантов в карточке совпали с отправителями успешных транзакций Anvil и с назначенными аккаунтами. [Карточка поставки с историей](acceptance/a01-delivery.png)

## А-02. Независимые ключи

**Ожидалось.** Второй рукав получает отказ при сливе по назначению первого. После корректного слива повторная транзакция не добавляет запись.

**Получено.** `wrong-hose` отклонён с `Unauthorized` от аккаунта `HOSE-02`. Команда `wrong-station` провела корректный слив ключом `HOSE-01`, затем проверила отказ `Unauthorized` при приёмке ключом `STATION-02`. `repeat-unload` отклонён с `InvalidDeliveryState` от ключа `HOSE-01`. Три отклонённые транзакции имеют статус `0` и пустой список событий. Снимки записей до и после каждого отказа совпали. В истории `DELIVERY-001` сохранился ровно один `UNLOAD-001`. [Вывод команд и квитанции Anvil](acceptance/a02-anvil-receipts.png)

## А-03. Изменённый паспорт

**Ожидалось.** Оригинал проходит сверку, а изменённый PDF отклоняется при сравнении с тем же SHA-256 в реестре.

**Получено.** `passport` вернул `Verified` для `PASSPORT-001.pdf` и `HashMismatch` для изменённой копии. В обоих случаях использован отпечаток `0xdd1a7f363481acef02c19729cf06ffdc915edafda1a58fb7b2b34faad955a4b9` из записи `BATCH-95-001`. В Edge команда «Сверить оригинал» показала совпадение. Появившаяся кнопка «Открыть PDF» открыла документ в новой вкладке. Сервер вернул HTTP 200 и те же байты, что лежат в исходном файле. Для изменённой копии сервер вернул HTTP 409, карточка сообщила о несовпадении и убрала кнопку открытия. Отдельная проверка отсутствующего файла показала «Файл паспорта недоступен». [Оригинал](acceptance/a03-original.png) · [Изменённая копия](acceptance/a03-altered.png)

## А-04. Поиск и срок продажи

**Ожидалось.** После приёмки станция появляется в выдаче «Только в наличии» с момента публикации до достижения границы двух часов. Снятие исключает АЗС из этой выдачи сразу.

| Команда или действие | Фактический результат в Anvil и Edge |
| --- | --- |
| `accept`, поиск `АИ-95` | `NeverPublished`. Карточка показывает «Продажа не опубликована». После включения «Только в наличии» выдача пуста. [До публикации](acceptance/a04-before-publication.png) |
| `happy`, поиск `АИ-95`, `AI-95` и `BATCH-95-001` | В выдаче наличия одна АЗС, `STATION-01`, по адресу «г. Макетный, ул. Схемная, 12». В карточке видны время обновления и паспорт партии. [Карточка после публикации](acceptance/a01-delivery.png) |
| `mixed`, затем `expiry before` | `Available` при `+7199` с, блок 23. Станция остаётся в выдаче наличия. [За секунду до границы](acceptance/a04-expiry-before.png) |
| `expiry at` | `Expired` при `+7200` с, блок 24. В общей выдаче статус «Срок наличия истёк», в выдаче наличия пусто. [На границе](acceptance/a04-expiry-at.png) |
| `expiry after` | `Expired` при `+7201` с, блок 25. Выдача наличия остаётся пустой. [Через секунду после границы](acceptance/a04-expiry-after.png) |
| `mixed`, затем `withdraw` | Повторная публикация вернула станцию в выдачу наличия. Снятие произошло через 3 секунды после публикации, в блоке 27. Anvil вернул `Withdrawn`, карточка показала «Снято с продажи», выдача наличия сразу опустела. [После снятия](acceptance/a04-withdrawn.png) |

Интервалы отсчитаны от времени публикации по отметкам блоков Anvil.

## А-05. Смешанное хранение

**Ожидалось.** Резервуар с двумя принятыми партиями показывает предупреждение и два паспорта, а каждая строка испытаний содержит номер своей партии.

**Получено.** После `mixed` поиск по `BATCH-95-002` с фильтром наличия оставил в карточке `STATION-01/TANK-01` обе партии и предупреждение «Смешанное хранение. Для каждой партии указан её паспорт». Оба паспорта прошли сверку из карточки. Все шесть строк испытаний совпали с учебными метаданными, включая номер партии. Октановое число 95,8 указано для `BATCH-95-001`, 96,2 — для `BATCH-95-002`. [Обе партии и результаты сверки](acceptance/a05-mixed.png)

## А-06. Воспроизводимость

**Ожидалось.** Из чистого клона можно собрать проект, развернуть реестры в Anvil, наполнить их учебными записями, открыть приложение и выполнить А-01—А-05.

**Получено.** `forge fmt --check` и `forge build` завершились успешно, `forge test` показал 23 пройденных теста. `npm.cmd ci` установил зависимости из файла блокировки. `Test-Metadata.ps1` подтвердил два исходных паспорта, распознал изменённый и отсутствующий файлы и связал две партии с общим резервуаром. Свежий Anvil вернул ID `31337`. Скрипт развернул `ParticipantRegistry` по адресу `0x5fbdb2315678afecb367f032d93f642f64180aa3` и `FuelTraceRegistry` по адресу `0xe7f1725e7734ce288f8367e1bb143e90bb3f0512`. Вызов `participantRegistry()` вернул адрес первого реестра. После `prepare` и `npm.cmd start` браузер показал две АЗС с неопубликованной продажей. На этой цепочке повторены А-01—А-05. [Приложение после развёртывания и наполнения](acceptance/a06-clean-clone.png)

Скриншоты карточек сняты в Edge при чтении этой локальной сети. Для А-02 в браузере показаны строки фактического вывода эмулятора и поля квитанций, прочитанные по RPC.
