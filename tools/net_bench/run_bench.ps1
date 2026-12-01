# Etapa 2, Passo 1: roda UM cenário de medição do servidor e mede CPU e RAM do processo de fora.
#   .\tools\net_bench\run_bench.ps1 -Godot <console.exe> -OutDir <pasta> -Name city_b8 -Scenario city -Bots 8
#   .\tools\net_bench\run_bench.ps1 -Godot <console.exe> -OutDir <pasta> -Name combat_s50 -Scenario combat -Synth 50
# -Bots N: N clientes de medição de verdade (tools/net_bench/bench_bot.tscn), no máximo 8 (MAX_PLAYERS).
# -Synth N: N jogadores sintéticos no servidor (server_metrics.gd), sem rede: mede o custo de CPU com mais de 8.
# Cada execução usa um banco SQLite novo dentro de -OutDir (contas de teste descartáveis).
# Saídas: <Name>.jsonl (amostras e resumo do servidor), <Name>_proc.csv (CPU e RAM), <Name>_bot<i>.json, logs.
param(
	[Parameter(Mandatory = $true)][string]$Godot,
	[Parameter(Mandatory = $true)][string]$OutDir,
	[Parameter(Mandatory = $true)][string]$Name,
	[string]$Scenario = "spread",
	[int]$Bots = 0,
	[int]$Synth = 0,
	[int]$Duration = 60,
	[int]$Warmup = 20,
	[int]$Port = 7795,
	[int]$HttpPort = 8795,
	[string]$TemplateDb = "",   # banco-modelo com as contas dos bots (seed_accounts.ps1); vazio = banco novo
	[string]$ExtraArgs = ""     # argumentos a mais do servidor, separados por espaço (ex.: "--aoi=off", Passo 2)
)
$ErrorActionPreference = "Stop"
$inv = [Globalization.CultureInfo]::InvariantCulture
New-Item -ItemType Directory -Force $OutDir | Out-Null
$db = Join-Path $OutDir "$Name.db"
# banco descartável desta execução (o SQLite em WAL guarda as escritas recentes no -wal: copia os três)
foreach ($ext in @("", "-wal", "-shm")) {
	if (Test-Path "$db$ext") { Remove-Item "$db$ext" -Force -Confirm:$false }
	if ($TemplateDb -ne "" -and (Test-Path "$TemplateDb$ext")) { Copy-Item "$TemplateDb$ext" "$db$ext" }
}
$metrics = Join-Path $OutDir "$Name.jsonl"
$proj = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
# o servidor só começa a contar quando o mundo fica pronto; os bots entram depois e precisam do aquecimento
$botWarm = 8
$serverArgs = @("--headless", "--path", "`"$proj`"", "--", "--server", "--port=$Port", "--http-port=$HttpPort",
	"--db=`"$db`"", "--test", "--metrics=`"$metrics`"", "--metrics-interval=5",
	"--metrics-duration=$Duration", "--metrics-warmup=$Warmup", "--metrics-label=$Name",
	"--bench-synth=$Synth", "--bench-scenario=$Scenario")
if ($ExtraArgs.Trim() -ne "") { $serverArgs += $ExtraArgs.Trim() -split "\s+" }
$null = Start-Process -FilePath $Godot -ArgumentList $serverArgs -PassThru -NoNewWindow `
	-RedirectStandardOutput (Join-Path $OutDir "$Name.server.log") -RedirectStandardError (Join-Path $OutDir "$Name.server.err")

# o _console.exe é só um lançador: o trabalho é do processo filho (o .exe sem "_console")
function Find-Child([int]$port) {
	Get-CimInstance Win32_Process | Where-Object {
		$_.CommandLine -like "*--port=$port*" -and $_.CommandLine -like "*--server*" -and $_.Name -notlike "*_console*" } |
		Select-Object -First 1
}
$child = $null
for ($i = 0; $i -lt 60 -and $null -eq $child; $i++) { Start-Sleep -Milliseconds 500; $child = Find-Child $Port }
if ($null -eq $child) { Write-Error "processo do servidor não encontrado"; exit 1 }
$proc = Get-Process -Id $child.ProcessId

# espera a API de login para os bots
$ok = $false
for ($i = 0; $i -lt 120 -and -not $ok; $i++) {
	try { Invoke-WebRequest -UseBasicParsing "http://127.0.0.1:$HttpPort/health" -TimeoutSec 1 | Out-Null; $ok = $true }
	catch { Start-Sleep -Milliseconds 500 }
}
$botProcs = @()
for ($b = 0; $b -lt $Bots; $b++) {
	$botArgs = @("--headless", "--path", "`"$proj`"", "res://tools/net_bench/bench_bot.tscn", "--",
		"--benchbot=127.0.0.1:$Port", "--auth-url=http://127.0.0.1:$HttpPort", "--name=Bench$b", "--class=warrior",
		"--bench-scenario=$Scenario", "--bench-index=$b", "--bench-duration=$($Duration - 10)", "--bench-warmup=$botWarm",
		"--bench-out=`"$(Join-Path $OutDir "$($Name)_bot$b.json")`"")
	$botProcs += Start-Process -FilePath $Godot -ArgumentList $botArgs -PassThru -NoNewWindow `
		-RedirectStandardOutput (Join-Path $OutDir "$($Name)_bot$b.log") -RedirectStandardError (Join-Path $OutDir "$($Name)_bot$b.err")
	Start-Sleep -Milliseconds 1500   # espalha o boot dos clientes
}

# CPU (% de UM núcleo e % da máquina) e RAM do servidor a cada 5 s
$csv = Join-Path $OutDir "$($Name)_proc.csv"
"t,cpu_core_pct,cpu_machine_pct,working_set_mb,private_mb" | Out-File -Encoding utf8 $csv
$cores = [Environment]::ProcessorCount
$t0 = Get-Date
$lastCpu = $proc.TotalProcessorTime.TotalSeconds
$lastT = $t0
while (-not $proc.HasExited) {
	Start-Sleep -Seconds 5
	try { $proc.Refresh() } catch { break }
	if ($proc.HasExited) { break }
	$now = Get-Date
	$cpu = $proc.TotalProcessorTime.TotalSeconds
	$dt = ($now - $lastT).TotalSeconds
	$core = 100.0 * ($cpu - $lastCpu) / $dt
	$line = [string]::Format($inv, "{0:F1},{1:F1},{2:F1},{3:F1},{4:F1}", ($now - $t0).TotalSeconds, $core, ($core / $cores),
		($proc.WorkingSet64 / 1MB), ($proc.PrivateMemorySize64 / 1MB))
	$line | Out-File -Encoding utf8 -Append $csv
	$lastCpu = $cpu
	$lastT = $now
	if (($now - $t0).TotalSeconds -gt ($Duration + $Warmup + 900)) { Write-Warning "tempo esgotado"; Stop-Process -Id $proc.Id -Confirm:$false; break }
}
foreach ($bp in $botProcs) { try { $bp.WaitForExit(30000) | Out-Null } catch {} }
# cliente de medição que ficou preso (o servidor já fechou): encerra só os desta execução (mesma porta)
Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like "*--benchbot=127.0.0.1:$Port*" } |
	ForEach-Object { Stop-Process -Id $_.ProcessId -Force -Confirm:$false -ErrorAction SilentlyContinue }
Write-Output "pronto: $metrics"
