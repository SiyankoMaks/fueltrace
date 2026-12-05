# FuelTrace

Самостоятельный учебный проект в рамках лабораторного практикума КубГУ по дисциплине «Блокчейн: инструменты и технологии». FuelTrace связывает паспорт качества партии бензина с подписанным событием умного сливного рукава, подтверждением приёмки на АЗС и сведениями о наличии топлива в продаже.

- [Техническое задание](TZ.md) описывает путь партии, требования к прототипу и критерии приёмки.
- В [исследовании](docs/research.md) собраны сравнение аналогов, схема поставки, полномочия участников, правовые условия и сюжет презентации.
- [Архитектура](docs/architecture.md) задаёт идентификаторы учебной поставки, модель двух реестров, переходы и обмен данными с приложением.
- [Сценарии тестов смарт-контрактов](docs/contract-tests.md) описывают рабочую поставку, отказы и состояния продажи.
- [Учебные метаданные и паспорта](data/README.md) содержат две поставки АИ-95, схему JSON и сценарии сверки PDF.
- [Дорожная карта](ROADMAP.md) показывает этапы работы, их статус и правила фиксации прогресса в GitHub.
- [Правила работы с проектом](AGENTS.md) описывают порядок разработки, проверки и подготовки материалов защиты.

## Запуск из чистого клона

Для реестров и эмуляции локальной цепочки проверены Foundry **1.10.1** и Solidity **0.8.39**. Forge скачивает версию компилятора, указанную в `foundry.toml`, при первой сборке. [Релиз Foundry](https://github.com/foundry-rs/foundry/releases/tag/v1.10.1) · [Релиз Solidity](https://github.com/argotorg/solidity/releases/tag/v0.8.39)

В Windows x64 установите Foundry через PowerShell.

```powershell
$fuelTraceFoundry = Join-Path $env:LOCALAPPDATA 'FuelTrace\foundry\v1.10.1'
New-Item -ItemType Directory -Force -Path $fuelTraceFoundry | Out-Null
$fuelTraceArchive = Join-Path $fuelTraceFoundry 'foundry_v1.10.1_win32_amd64.zip'
curl.exe --fail --location 'https://github.com/foundry-rs/foundry/releases/download/v1.10.1/foundry_v1.10.1_win32_amd64.zip' --output $fuelTraceArchive
if ($LASTEXITCODE -ne 0) { throw 'Foundry download failed.' }
if ((Get-FileHash -LiteralPath $fuelTraceArchive -Algorithm SHA256).Hash -ne '997c006ff3ba51f685886c1cb4d4a81eae3643b531ede0a1b84b312507f46d8e') {
    throw 'Foundry archive SHA-256 mismatch.'
}
Expand-Archive -LiteralPath $fuelTraceArchive -DestinationPath $fuelTraceFoundry -Force
$env:Path = "$fuelTraceFoundry;$env:Path"
```

Для второго окна PowerShell добавьте тот же каталог в `PATH` командой `$env:Path = "$(Join-Path $env:LOCALAPPDATA 'FuelTrace\foundry\v1.10.1');$env:Path"`. Для Linux или macOS используйте `foundryup --install 1.10.1` после установки Foundryup. [Инструкция Foundry](https://www.getfoundry.sh/introduction/installation/)

Клонируйте репозиторий, затем проверьте форматирование, сборку и тесты.

```powershell
git clone https://github.com/SiyankoMaks/fueltrace.git
Set-Location fueltrace
forge --version
anvil --version
cast --version
forge fmt --check
forge build
forge test
```

Ожидаются успешная сборка и 23 пройденных теста. Проверки реестров охватывают Ф-01—Ф-06, а `testProbeReportsChainContext` проверяет окружение.

### Проверка одной командой в Windows

Из корня клона запустите сценарий в одном окне PowerShell.

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\script\Test-Environment.ps1
```

Для запуска из другой папки укажите полный путь к скрипту. Он находит конфигурацию относительно своего файла, выполняет проверки Forge, запускает отдельный Anvil, развёртывает тестовый контракт и проверяет его ответы. Ожидаемые результаты — ID цепочки `31337`, адрес контракта, сдвиги времени в секундах (`7199`, `7200`, `7201`) и строка `FuelTrace environment check passed.` Скрипт останавливает запущенный им Anvil. Для проверки с отдельными командами используйте два окна PowerShell.

### Проверка по шагам в двух окнах

Из корня клона запустите Anvil в первом окне.

```powershell
$fuelTraceNetwork = Get-Content -Raw config/anvil.example.json | ConvertFrom-Json
$fuelTraceRpc = [uri]$fuelTraceNetwork.rpcUrl
anvil --host $fuelTraceRpc.Host --port $fuelTraceRpc.Port --chain-id $fuelTraceNetwork.chainId --hardfork cancun --quiet
```

Во втором окне из того же каталога проверьте ID сети, разверните тестовый контракт от первого аккаунта Anvil и прочитайте его состояние.

```powershell
$fuelTraceNetwork = Get-Content -Raw config/anvil.example.json | ConvertFrom-Json
$fuelTraceRpc = $fuelTraceNetwork.rpcUrl
$fuelTraceActualId = cast chain-id --rpc-url $fuelTraceRpc
if ($LASTEXITCODE -ne 0 -or $fuelTraceActualId -ne [string]$fuelTraceNetwork.chainId) {
    throw 'Anvil chain ID mismatch.'
}
$fuelTraceAccounts = cast rpc --rpc-url $fuelTraceRpc eth_accounts | ConvertFrom-Json
$fuelTraceProbe = forge create test/Environment.t.sol:EnvironmentProbe --rpc-url $fuelTraceRpc --from $fuelTraceAccounts[0] --unlocked --broadcast --json | ConvertFrom-Json
$fuelTraceProbe.deployedTo
cast call --rpc-url $fuelTraceRpc $fuelTraceProbe.deployedTo 'chainId()(uint256)'
cast call --rpc-url $fuelTraceRpc $fuelTraceProbe.deployedTo 'chainTime()(uint256)'
```

Ожидаемый результат — адрес контракта, ID `31337` и отметка времени цепочки в секундах Unix. Для другой локальной сети задайте URL с нужным портом и ID в своей копии `config/anvil.example.json` и используйте её в обоих окнах. Остановить Anvil можно сочетанием `Ctrl+C` в первом окне.

### Развёртывание реестров в Anvil

Запустите Anvil командой из первого окна предыдущего раздела. Во втором окне из корня проекта выполните команды ниже.

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\script\Deploy-Local.ps1
$fuelTraceDeployment = Get-Content -Raw deployments/local.json | ConvertFrom-Json
$fuelTraceDeployment
cast call --rpc-url $fuelTraceDeployment.rpcUrl $fuelTraceDeployment.fuelTraceRegistry 'participantRegistry()(address)'
```

Для PowerShell 7 используйте `pwsh -NoProfile -File ./script/Deploy-Local.ps1`. При использовании своей конфигурации передайте её путь через `-ConfigPath`. Скрипт проверяет ID локальной сети и использует первый аккаунт Anvil как администратора. После двух успешных транзакций он проверяет контракты по RPC и сохраняет адреса и первый блок развёртывания в `deployments/local.json`. Последний вызов должен вернуть адрес `participantRegistry` из этого файла. После чистого перезапуска Anvil повторите развёртывание. [Поля конфигурации и ABI](docs/architecture.md#развёртывание-и-передача-конфигурации)

### Проверка учебных данных

Для проверки нужны PowerShell 7.4 или новее и файлы репозитория. Выполните команду из корня клона.

```powershell
pwsh -NoProfile -File ./script/Test-Metadata.ps1
```

Если Windows сообщает, что `pwsh` не найден, укажите полный путь к `pwsh.exe`. Если PowerShell 7 ещё не установлен, установите его и откройте новое окно терминала. [Инструкция Microsoft](https://learn.microsoft.com/ru-ru/powershell/scripting/install/install-powershell-on-windows)

Ожидаются `Verified` для двух исходных PDF, две партии в продаже `STATION-01/TANK-01`, `HashMismatch` для изменённой копии, `MissingFile` для отсутствующего PDF и строка `FuelTrace metadata check passed.` [Формат JSON, правила сверки и подготовка PDF](data/README.md)
