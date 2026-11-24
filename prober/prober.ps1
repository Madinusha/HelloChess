# Пробер: фоновая нагрузка на API HelloChess для демонстрации SLI/SLO/SLA.
# Два режима:
#   normal - только успешные операции (SLI держатся у цели)
#   attack - имитация деградации: неверные логины (401) и запросы к несуществующим ресурсам (404)
#
# Примеры:
#   .\prober.ps1 -BaseUrl http://192.168.49.2:30080 -Mode normal
#   .\prober.ps1 -BaseUrl http://192.168.49.2:30080 -Mode attack
#   .\prober.ps1 -BaseUrl http://192.168.49.2:30080 -Mode normal -DurationMin 5
#
# Остановка: Ctrl+C (или -DurationMin N для автоостановки через N минут).

param(
    [string]$BaseUrl = "http://localhost:8080",
    [ValidateSet("normal", "attack")]
    [string]$Mode = "normal",
    [int]$IntervalMs = 1000,
    [double]$DurationMin = 0,                # 0 = бесконечно, до Ctrl+C
    [string]$Nickname = "sli_probe",
    [string]$Password = "probe-Passw0rd",
    [double]$BadLoginShare = 0.6             # доля неверных логинов в режиме attack
)

$ProgressPreference = 'SilentlyContinue'

# --- HTTP-хелпер: возвращает код статуса (0 = сеть недоступна) ---
function Invoke-Probe {
    param([string]$Method, [string]$Path, [string]$Json, $Session, [hashtable]$ExtraHeaders)
    try {
        $p = @{
            Uri    = "$BaseUrl$Path"
            Method = $Method
            WebSession = $Session
            TimeoutSec = 20
            UseBasicParsing = $true
            MaximumRedirection = 0   # видеть реальные коды (302 на /login - это "не аутентифицирован")
        }
        if ($Json) { $p.Body = $Json; $p.ContentType = 'application/json' }
        if ($ExtraHeaders) { $p.Headers = $ExtraHeaders }
        # PowerShell 7+: не бросать исключение на 4xx/5xx
        if ($PSVersionTable.PSVersion.Major -ge 7) { $p.SkipHttpErrorCheck = $true }
        $resp = Invoke-WebRequest @p
        return [int]$resp.StatusCode
    } catch {
        if ($_.Exception.Response) { return [int]$_.Exception.Response.StatusCode }
        return 0
    }
}

# --- CSRF: cookie XSRF-TOKEN -> заголовок X-XSRF-TOKEN (значение в cookie URL-закодировано) ---
function Get-CsrfHeader {
    param($Session)
    $cookie = $Session.Cookies.GetCookies($BaseUrl) | Where-Object { $_.Name -eq 'XSRF-TOKEN' } | Select-Object -First 1
    if ($cookie) { return @{ 'X-XSRF-TOKEN' = [System.Uri]::UnescapeDataString($cookie.Value) } }
    return @{}
}

function Log {
    param([string]$Op, [int]$Status)
    $mark = if ($Status -ge 200 -and $Status -lt 300) { "OK " } elseif ($Status -eq 0) { "ERR" } else { "BAD" }
    Write-Host ("{0}  {1,-38} -> {2}  {3}" -f (Get-Date -Format 'HH:mm:ss'), $Op, $mark, $Status)
}

$session = New-Object Microsoft.PowerShell.Commands.WebRequestSession

# --- Инициализация: получить CSRF-cookie и заведомо существующего пользователя ---
Invoke-Probe 'GET' '/' $null $session | Out-Null
$csrf = Get-CsrfHeader $session

$loginBody = @{ nickname = $Nickname; password = $Password } | ConvertTo-Json -Compress
$code = Invoke-Probe 'POST' '/api/users/login' $loginBody $session $csrf
if ($code -ne 200) {
    Write-Host "Пользователь $Nickname не залогинился ($code), регистрирую..."
    $csrf = Get-CsrfHeader $session
    $regBody = @{ nickname = $Nickname; password = $Password; email = "sli_probe@hellochess.local" } | ConvertTo-Json -Compress
    $reg = Invoke-Probe 'POST' '/api/users/register' $regBody $session $csrf
    Write-Host "Регистрация: $reg"
    $csrf = Get-CsrfHeader $session
    $code = Invoke-Probe 'POST' '/api/users/login' $loginBody $session $csrf
}
if ($code -ne 200) {
    Write-Warning "Не удалось залогиниться ($code). Проверьте CSRF-cookie (см. Get-CsrfHeader) и доступность $BaseUrl"
}
Log "POST /api/users/login (init)" $code

Write-Host ""
Write-Host "=== Режим: $Mode, интервал ${IntervalMs}ms, цель: $BaseUrl ==="
Write-Host ""

# --- Основной цикл ---
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$iter = 0
while ($true) {
    $iter++
    $csrf = Get-CsrfHeader $session

    if ($Mode -eq "normal") {
        # каждый цикл: успешный логин (бизнес-операция) + GET-запросы с сессией
        Log "POST /api/users/login" (Invoke-Probe 'POST' '/api/users/login' $loginBody $session $csrf)
        Log "GET  /api/users/top" (Invoke-Probe 'GET' '/api/users/top' $null $session)
        Log "GET  /api/chaos/probe" (Invoke-Probe 'GET' '/api/chaos/probe' $null $session)
    }
    else {
        # attack: доля неверных логинов -> chess_logins{result="failure"} и 401
        $badLogin = @{ nickname = $Nickname; password = "wrong-password" } | ConvertTo-Json -Compress
        if ((Get-Random -Minimum 0.0 -Maximum 1.0) -lt $BadLoginShare) {
            Log "POST /api/users/login (WRONG pwd)" (Invoke-Probe 'POST' '/api/users/login' $badLogin $session $csrf)
        } else {
            Log "POST /api/users/login" (Invoke-Probe 'POST' '/api/users/login' $loginBody $session $csrf)
        }
        # запросы к несуществующему ресурсу -> 404
        Log "GET  /api/game/ghost/status" (Invoke-Probe 'GET' '/api/game/ghost/status' $null $session)
        Log "GET  /api/chaos/probe" (Invoke-Probe 'GET' '/api/chaos/probe' $null $session)
    }

    if ($DurationMin -gt 0 -and $sw.Elapsed.TotalMinutes -ge $DurationMin) { break }
    Start-Sleep -Milliseconds $IntervalMs
}

Write-Host ""
Write-Host "Пробер остановлен: итераций $iter, время $([math]::Round($sw.Elapsed.TotalMinutes, 1)) мин."
