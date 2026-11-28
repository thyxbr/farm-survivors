# Etapa 2, Passo 1: cria um banco SQLite de teste com as contas Bench0..Bench(N-1) (senha dos bots), para os
# cenários com vários clientes. O servidor aceita só 3 cadastros por IP por hora em cada processo
# (AccountStore.REGISTER_MAX): este script sobe o servidor várias vezes, cadastra 3 contas por vez pela API
# HTTP de verdade e fecha. O resultado é um banco-modelo que o run_bench.ps1 copia (-TemplateDb) a cada cenário.
#   .\tools\net_bench\seed_accounts.ps1 -Godot <console.exe> -DbPath <arquivo.db> -Count 8
param(
	[Parameter(Mandatory = $true)][string]$Godot,
	[Parameter(Mandatory = $true)][string]$DbPath,
	[int]$Count = 8,
	[int]$Port = 7899,
	[int]$HttpPort = 8899
)
$ErrorActionPreference = "Stop"
$proj = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$pass = "bench-1234"   # a mesma de tools/net_bench/bench_bot.gd
$next = 0
while ($next -lt $Count) {
	$sargs = @("--headless", "--path", "`"$proj`"", "--", "--server", "--port=$Port", "--http-port=$HttpPort", "--db=`"$DbPath`"")
	$p = Start-Process -FilePath $Godot -ArgumentList $sargs -PassThru -NoNewWindow `
		-RedirectStandardOutput "$DbPath.seed.log" -RedirectStandardError "$DbPath.seed.err"
	$up = $false
	for ($i = 0; $i -lt 120 -and -not $up; $i++) {
		try { Invoke-WebRequest -UseBasicParsing "http://127.0.0.1:$HttpPort/health" -TimeoutSec 1 | Out-Null; $up = $true }
		catch { Start-Sleep -Milliseconds 500 }
	}
	for ($k = 0; $k -lt 3 -and $next -lt $Count; $k++) {
		$body = @{ user = "Bench$next"; pass = $pass } | ConvertTo-Json
		try {
			$r = Invoke-WebRequest -UseBasicParsing -Method Post -ContentType "application/json" -Body $body `
				"http://127.0.0.1:$HttpPort/auth/register" -TimeoutSec 30
			Write-Output "Bench$next : $($r.StatusCode)"
		} catch { Write-Output "Bench$next : $($_.Exception.Message)" }
		$next++
	}
	# fecha o servidor de teste (processo filho do lançador e o lançador)
	Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like "*--port=$Port*" -and $_.CommandLine -like "*--server*" } |
		ForEach-Object { Stop-Process -Id $_.ProcessId -Force -Confirm:$false -ErrorAction SilentlyContinue }
	Start-Sleep -Seconds 2
}
Write-Output "banco-modelo pronto: $DbPath"
