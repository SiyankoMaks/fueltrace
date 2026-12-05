#Requires -Version 7.4
param(
    [string]$DataDirectory = (Join-Path (Split-Path -Parent $PSScriptRoot) 'data')
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function New-Index {
    param([object[]]$Records, [string]$Field)

    $index = @{}
    foreach ($record in $Records) {
        $key = $record[$Field]
        if ($index.ContainsKey($key)) { throw "Duplicate ${Field}: $key." }
        $index[$key] = $record
    }
    return $index
}

function Get-PassportStatus {
    param([string]$Path, [string]$ExpectedSha256)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return 'MissingFile' }
    $actual = '0x' + (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -cne $ExpectedSha256) { return 'HashMismatch' }
    return 'Verified'
}

$dataDirectory = (Resolve-Path -LiteralPath $DataDirectory).Path
$schemaPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'data/metadata.schema.json'
$source = Get-Content -Raw -Encoding utf8 -LiteralPath (Join-Path $dataDirectory 'example.json')
if (-not (Test-Json -Json $source -SchemaFile $schemaPath)) { throw 'Metadata does not match the schema.' }
$data = $source | ConvertFrom-Json -AsHashtable

$participants = New-Index $data.participants 'participantId'
$trucks = New-Index $data.trucks 'truckId'
$hoses = New-Index $data.hoses 'hoseId'
$stations = New-Index $data.stations 'stationId'
$passports = New-Index $data.passports 'batchId'
$null = New-Index $data.passports 'passportId'
$dispatches = New-Index $data.dispatches 'deliveryId'
$unloads = New-Index $data.unloads 'deliveryId'
$null = New-Index $data.unloads 'unloadId'
$acceptances = New-Index $data.acceptances 'deliveryId'
$accounts = @($data.administrator) + $data.participants + $data.hoses
$null = New-Index $accounts 'accountIndex'
$null = New-Index $accounts 'signer'

foreach ($truck in $data.trucks) {
    if ($participants[$truck.carrierId]?['role'] -cne 'Carrier') {
        throw "Truck $($truck.truckId) refers to an unknown carrier."
    }
}
foreach ($hose in $data.hoses) {
    if ($participants[$hose.carrierId]?['role'] -cne 'Carrier') {
        throw "Hose $($hose.hoseId) refers to an unknown carrier."
    }
}
foreach ($station in $data.stations) {
    if ($participants[$station.stationId]?['role'] -cne 'Station') {
        throw "Station $($station.stationId) has no station account."
    }
}

foreach ($passport in $data.passports) {
    $supplier = $participants[$passport.supplierId]
    if (-not $supplier -or $supplier.role -cne 'Supplier' -or $passport.signer -cne $supplier.signer) {
        throw "Batch $($passport.batchId) has the wrong supplier or signer."
    }
    $issuedOn = [datetime]::ParseExact($passport.issuedOn, 'yyyy-MM-dd', [cultureinfo]::InvariantCulture)
    if ($issuedOn -gt [datetimeoffset]::FromUnixTimeSeconds($passport.registeredAt).UtcDateTime.Date) {
        throw "Batch $($passport.batchId) was registered before its passport was issued."
    }
    $null = New-Index $passport.tests 'name'
    if ($passport.pdfPath -cne "passports/$($passport.passportId).pdf") {
        throw "Batch $($passport.batchId) has the wrong original PDF path."
    }
    $status = Get-PassportStatus (Join-Path $dataDirectory $passport.pdfPath) $passport.sha256
    if ($status -cne 'Verified') { throw "Original PDF for $($passport.batchId): $status." }
    Write-Output "$($passport.batchId): $status"
}

foreach ($dispatch in $data.dispatches) {
    $passport = $passports[$dispatch.batchId]
    $truck = $trucks[$dispatch.truckId]
    $hose = $hoses[$dispatch.hoseId]
    if (-not $passport -or $dispatch.signer -cne $passport.signer -or
        $dispatch.dispatchedAt -lt $passport.registeredAt) {
        throw "Dispatch $($dispatch.deliveryId) has the wrong batch, signer or time."
    }
    if (-not $truck -or -not $hose -or $truck.carrierId -cne $dispatch.carrierId -or $hose.carrierId -cne $dispatch.carrierId -or
        $dispatch.compartmentId -cnotin $truck.compartmentIds -or -not $stations.ContainsKey($dispatch.stationId)) {
        throw "Dispatch $($dispatch.deliveryId) has invalid transport or destination details."
    }
}

foreach ($unload in $data.unloads) {
    $dispatch = $dispatches[$unload.deliveryId]
    if (-not $dispatch) { throw "Unload $($unload.unloadId) has no dispatch." }
    foreach ($field in 'batchId', 'carrierId', 'truckId', 'compartmentId', 'hoseId', 'stationId') {
        if ($unload[$field] -cne $dispatch[$field]) {
            throw "Unload $($unload.unloadId) differs from its dispatch in $field."
        }
    }
    if ($unload.signer -cne $hoses[$dispatch.hoseId].signer) {
        throw "Unload $($unload.unloadId) has the wrong hose signer."
    }
    if ($unload.occurredAt -lt $dispatch.dispatchedAt -or $unload.recordedAt -lt $unload.occurredAt) {
        throw "Unload $($unload.unloadId) has invalid timestamps."
    }
}

foreach ($acceptance in $data.acceptances) {
    $unload = $unloads[$acceptance.deliveryId]
    if (-not $unload -or $unload.unloadId -cne $acceptance.unloadId -or
        $unload.stationId -cne $acceptance.stationId -or $acceptance.acceptedAt -lt $unload.recordedAt) {
        throw "Acceptance $($acceptance.deliveryId) has the wrong unload, station or time."
    }
    if ($acceptance.signer -cne $participants[$acceptance.stationId].signer -or
        $acceptance.tankId -cnotin $stations[$acceptance.stationId].tankIds) {
        throw "Acceptance $($acceptance.deliveryId) has the wrong signer or tank."
    }
}

$saleTanks = @{}
$hasMixedSale = $false
foreach ($sale in $data.sales) {
    $tankKey = "$($sale.stationId)/$($sale.tankId)"
    if ($saleTanks.ContainsKey($tankKey)) { throw "Duplicate sale for $tankKey." }
    $saleTanks[$tankKey] = $true
    $batchIds = @{}
    foreach ($deliveryId in $sale.deliveryIds) {
        $acceptance = $acceptances[$deliveryId]
        if (-not $acceptance -or $acceptance.stationId -cne $sale.stationId -or
            $acceptance.tankId -cne $sale.tankId -or $acceptance.acceptedAt -gt $sale.updatedAt) {
            throw "Sale $tankKey has no matching prior acceptance for $deliveryId."
        }
        $batchId = $dispatches[$deliveryId].batchId
        if ($passports[$batchId].grade -cne $sale.grade) { throw "Sale $tankKey has a grade mismatch for $batchId." }
        $batchIds[$batchId] = $true
    }
    $expiresAt = if ($sale.forSale) { $sale.updatedAt + 7200 } else { 0 }
    if ($sale.signer -cne $participants[$sale.stationId].signer -or $sale.expiresAt -ne $expiresAt) {
        throw "Sale $tankKey has the wrong signer or expiration time."
    }
    if ($sale.forSale -and $batchIds.Count -gt 1) {
        $hasMixedSale = $true
        Write-Output "$tankKey mixed sale: $(($batchIds.Keys | Sort-Object) -join ', ')"
    }
}
if (-not $hasMixedSale) { throw 'A mixed sale fixture with distinct batches is required.' }

$scenario = $data.passportCheck
$passport = $passports[$scenario.batchId]
if (-not $passport) { throw "Passport scenario refers to unknown batch $($scenario.batchId)." }
$altered = Get-PassportStatus (Join-Path $dataDirectory $scenario.alteredPdfPath) $passport.sha256
$missing = Get-PassportStatus (Join-Path $dataDirectory $scenario.missingPdfPath) $passport.sha256
if ($altered -cne 'HashMismatch' -or $missing -cne 'MissingFile') {
    throw "Passport scenario expected HashMismatch and MissingFile, got $altered and $missing."
}
Write-Output "$($scenario.batchId) altered PDF: $altered"
Write-Output "$($scenario.batchId) missing PDF: $missing"
Write-Output 'FuelTrace metadata check passed.'
