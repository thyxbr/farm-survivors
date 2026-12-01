# uso: summarize.ps1 <pasta> <prefixo...>  -> uma linha por execução com o resumo do servidor e dos bots
param([string]$Dir, [string[]]$Names)
$inv = [Globalization.CultureInfo]::InvariantCulture
function F($v, $d = 1) { if ($null -eq $v) { return "-" }; return ([double]$v).ToString("F$d", $inv) }
"nome | jog | sint | vivos | acord | quadro_avg | p99 | wall_avg | passos | snap_rows/jog | snap_B/jog | build_us | refresh_us | enet_KB/s | pk/s | payload_KB/s | por_jog_KB/s | snapshot_KB/s | spawned_KB/s | unseen/s | relay_KB/s | conj_med | conj_max | WS_MB | cpu_nucleo_pct | bots ok/total | recv_KB/s | recv_pk/s | snaps/s | monstros_vistos | rtt | virt_KB/s/obs | virt_rows"
foreach ($n in $Names) {
	$f = Join-Path $Dir "$n.jsonl"
	if (-not (Test-Path $f)) { "$n | (sem arquivo)"; continue }
	$lines = Get-Content $f
	$s = $lines | Where-Object { $_ -like '*"summary":true*' } | Select-Object -Last 1 | ConvertFrom-Json
	if ($null -eq $s) { "$n | (sem resumo)"; continue }
	$m = $s.msgs
	$snapKB = if ($m.enemy_snapshot) { $m.enemy_snapshot.bytes_s / 1024 } else { 0 }
	$spKB = if ($m.enemy_spawned) { $m.enemy_spawned.bytes_s / 1024 } else { 0 }
	$un = if ($m.enemy_unseen) { $m.enemy_unseen.msgs_s } else { 0 }
	$rl = if ($m.player_state_relay) { $m.player_state_relay.bytes_s / 1024 } else { 0 }
	$proc = Join-Path $Dir "$($n)_proc.csv"
	$ws = "-"; $cpu = "-"
	if (Test-Path $proc) {
		$rows = Import-Csv $proc
		if ($rows.Count -gt 4) { $rows = $rows[4..($rows.Count - 1)] }
		$ws = F (($rows | Measure-Object -Property working_set_mb -Average).Average) 0
		$cpu = F (($rows | Measure-Object -Property cpu_core_pct -Average).Average) 1
	}
	$bots = Get-ChildItem $Dir -Filter "$($n)_bot*.json" -ErrorAction SilentlyContinue
	$bok = 0; $btot = 0; $rk = @(); $rp = @(); $sn = @(); $ev = @(); $rt = @()
	foreach ($b in $bots) {
		$j = Get-Content $b.FullName -Raw | ConvertFrom-Json
		$btot++; if ($j.ok) { $bok++ }
		if ($j.ok -and $j.avg) { $rk += $j.avg.recv_kb_s; $rp += $j.avg.recv_packets_s; $sn += $j.avg.snapshots_s; $ev += $j.avg.enemies_replicated; $rt += $j.avg.rtt_ms }
	}
	function A($a) { if ($a.Count -eq 0) { return $null }; return ($a | Measure-Object -Average).Average }
	$aoi = $s.aoi
	$refresh = if ($aoi.enabled) { F $aoi.refresh_us_avg 0 } else { "-" }
	$cm = if ($aoi.enabled) { F $aoi.set_avg 1 } else { "-" }
	$cx = if ($aoi.enabled) { F $aoi.set_max 0 } else { "-" }
	$vk = if ($aoi.enabled) { F $aoi.synthetic_kb_s_per_observer 1 } else { "-" }
	$vr = if ($aoi.enabled) { F $aoi.synthetic_rows_avg 1 } else { "-" }
	"$n | $(F $s.players_ready 1) | $($s.players_synthetic) | $(F $s.enemies.alive 0) | $(F $s.enemies.awake 0) | $(F $s.frame_ms.avg 2) | $(F $s.frame_ms.p99_avg 2) | $(F $s.frame_ms.wall_avg 2) | $(F $s.frame_ms.steps_avg 2) | $(F $s.snapshot.rows 1) | $(F $s.snapshot.bytes 0) | $(F $s.snapshot.build_us_avg 0) | $refresh | $(F $s.enet.sent_kb_s 1) | $(F $s.enet.sent_packets_s 0) | $(F $s.payload_out_kb_s 1) | $(F $s.per_player_out_kb_s 1) | $(F $snapKB 1) | $(F $spKB 2) | $(F $un 2) | $(F $rl 1) | $cm | $cx | $ws | $cpu | $bok/$btot | $(F (A $rk) 1) | $(F (A $rp) 0) | $(F (A $sn) 1) | $(F (A $ev) 1) | $(F (A $rt) 0) | $vk | $vr"
}
