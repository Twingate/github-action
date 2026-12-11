$ErrorActionPreference = 'Stop'
$App = 'Twingate.dev'
$Summary = if ($env:GITHUB_STEP_SUMMARY) { $env:GITHUB_STEP_SUMMARY } else { 'NUL' }

function Result($text) { Write-Output "RESULT: $text"; Add-Content -Path $Summary -Value "- $text" }

foreach ($v in 'ACTIONS_ID_TOKEN_REQUEST_URL', 'ACTIONS_ID_TOKEN_REQUEST_TOKEN') {
    "${v}: $(if ([Environment]::GetEnvironmentVariable($v)) { 'set' } else { 'MISSING' }) in the step"
}

gh release download $env:RELEASE --repo $env:GITHUB_REPOSITORY --pattern $env:INSTALLER --dir $env:RUNNER_TEMP
Start-Process -FilePath (Join-Path $env:RUNNER_TEMP $env:INSTALLER) -ArgumentList '/quiet' -Wait
Start-Sleep -Seconds 5
Stop-Process -Name $App -Force -ErrorAction SilentlyContinue

$deadline = (Get-Date).AddSeconds(90)
while (-not ([IO.Directory]::GetFiles('\\.\pipe\') -like '*\Twingate\service*')) {
    if ((Get-Date) -gt $deadline) { throw 'The engine pipe never came up' }
    Start-Sleep -Seconds 1
}

& "$env:ProgramFiles\$App\twingate-cli.exe" account add --wif --network $env:WIF_NETWORK --service-account-id $env:WIF_SERVICE_ACCOUNT_ID --issuer github_actions
Result "account add --wif exited with $LASTEXITCODE"

$reached = $false
$deadline = (Get-Date).AddSeconds(90)
while (-not $reached -and (Get-Date) -lt $deadline) {
    try { $reached = (Invoke-WebRequest $env:WIF_RESOURCE -TimeoutSec 10).StatusCode -eq 200 }
    catch { Start-Sleep -Seconds 1 }
}

function Read-Shared($path) {
    $stream = [IO.FileStream]::new($path, 'Open', 'Read', 'ReadWrite, Delete')
    try { [IO.StreamReader]::new($stream).ReadToEnd() } finally { $stream.Dispose() }
}

Get-ChildItem "$env:ProgramData\$App\logs" -Filter *.log -Recurse |
    ForEach-Object { (Read-Shared $_.FullName) -split "`r?`n" } |
    Select-String -Pattern 'wif|issuer' -Context 0, 3 |
    ForEach-Object { $_.Line; $_.Context.PostContext } |
    ForEach-Object { $_ -replace 'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*', '<jwt>' } |
    Select-Object -First 150

if ($reached) { Result 'signed in and reached the resource' }
else { Result 'did not reach the resource'; exit 1 }
