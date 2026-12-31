@echo off
title Twitch for Midnight Pier
set "MP_FILE=%~f0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$part = [IO.File]::ReadAllText($env:MP_FILE) -split '(?m)^::::: .+\r?\n'; . ([scriptblock]::Create($part[1]))"
exit /b
::::: install.ps1
# The first part of the download for Windows, see make-download.py. Puts the helper on the computer, or takes it off again.
$ErrorActionPreference = 'Stop'
$place = Join-Path $env:LOCALAPPDATA 'MidnightPierTwitch'
$script = Join-Path $place 'twitch-helper.ps1'
$link = Join-Path ([Environment]::GetFolderPath('Startup')) 'Midnight Pier Twitch.lnk'

function Stop-Helper {
    $old = Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" | Where-Object { $_.CommandLine -like '*MidnightPierTwitch\twitch-helper.ps1*' }
    foreach ($one in $old) { cmd.exe /c "taskkill /PID $($one.ProcessId) /T /F >nul 2>&1" }
}

try {
    Write-Host ''
    Write-Host '  Twitch for Midnight Pier' -ForegroundColor White
    Write-Host ''
    if (Test-Path $link) {
        Write-Host '  It is already on this computer.'
        $answer = Read-Host '  Press Enter to install it again, or type R and press Enter to remove it'
    }
    else {
        Write-Host '  This adds a small program that plays Twitch on the cinema screens.'
        Write-Host '  It starts with Windows and uses Chrome or Edge in the background.'
        Write-Host '  To remove it later, open this file again.'
        Write-Host ''
        $answer = Read-Host '  Press Enter to install it, or close this window'
    }
    Stop-Helper
    Write-Host ''
    if ($answer -eq 'R') {
        Remove-Item $link
        Start-Sleep 1
        if (Test-Path $place) { Remove-Item $place -Recurse -Force }
        Write-Host '  Removed.'
    }
    else {
        New-Item $place -ItemType Directory -Force | Out-Null
        [IO.File]::WriteAllText($script, $part[2])
        [IO.File]::WriteAllText((Join-Path $place 'twitch.html'), $part[3])
        $new = (New-Object -ComObject WScript.Shell).CreateShortcut($link)
        $new.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $new.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script`""
        $new.WindowStyle = 7
        $new.Description = 'Plays Twitch on the cinema screens in Midnight Pier'
        $new.Save()
        Invoke-Item $link
        Write-Host '  Checking...'
        $on = $false
        for ($i = 0; $i -lt 20 -and -not $on; $i++) {
            Start-Sleep -Milliseconds 500
            try { $on = (Invoke-WebRequest 'http://localhost:8792/hello' -UseBasicParsing -TimeoutSec 2 -Headers @{ Origin = 'https://theodorectodd-lang.github.io' }).Content -like 'midnight pier*' } catch { }
        }
        if ($on) { Write-Host '  Done. Go back to the game, Twitch starts by itself.' -ForegroundColor Green }
        else { Write-Host '  It is installed, but it did not start. Restart the computer and try Twitch again.' -ForegroundColor Yellow }
    }
}
catch { Write-Host "  That did not work: $_" -ForegroundColor Red }
Write-Host ''
Read-Host '  Press Enter to close this window' | Out-Null
::::: twitch-helper.ps1
# Plays Twitch for the cinema screens. For Windows; twitch-helper.py is the same for the Mac. See README.md here.
#
# The browser in the game can't play Twitch, so this opens a hidden Edge or Chrome that can, and lets the cinema page fetch the
# picture from it. Everything stays on this computer. It only takes the name of a channel, and only from the cinema page.

$Port = 8792
$Ourselves = "http://localhost:$Port"
$Pages = 'https://theodorectodd-lang.github.io', 'http://localhost:8080'
$Profile_ = Join-Path $env:LOCALAPPDATA 'MidnightPierTwitch\browser'
$Bars = 143    # how much of the hidden window is tabs and address bar
$Quiet = 12   # seconds without a word from the cinema page before the browser closes

$Browser = @(
    "$env:ProgramFiles\Google\Chrome\Application\chrome.exe"
    "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe"
    "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe"
    "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"
    "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1

$now = @{ n = 0; process = $null; heard = Get-Date; offer = ''; answer = ''; state = '' }

function Close-Browser {
    if ($now.process -and -not $now.process.HasExited) { & taskkill.exe /PID $now.process.Id /T /F 2>&1 | Out-Null }
    $now.process = $null
}

function Start-Browser([string]$channel, [int]$high) {
    Close-Browser
    $now.n++
    $now.offer = $now.answer = ''
    $now.state = 'starting'
    $now.heard = Get-Date
    $wide = [int]($high * 16 / 9)
    $now.process = Start-Process -FilePath $Browser -PassThru -ArgumentList @(
        '--headless=new', "--user-data-dir=`"$Profile_`"", "--window-size=$wide,$($high + $Bars)", '--no-first-run'
        '--autoplay-policy=no-user-gesture-required', '--auto-accept-this-tab-capture', '--disable-audio-output'
        '--disable-features=WebRtcHideLocalIpsWithMdns,GetDisplayMediaRequiresUserActivation'
        '--disable-background-timer-throttling', '--disable-renderer-backgrounding'
        "`"$Ourselves/twitch.html?n=$($now.n)&c=$channel`""
    )
}

function Send-Reply($context, [int]$code, [string]$body = '', [string]$kind = 'text/plain') {
    $r = $context.Response
    $origin = $context.Request.Headers['Origin']
    $r.StatusCode = $code
    if ($origin -and $Pages -ccontains $origin) {
        $r.Headers['Access-Control-Allow-Origin'] = $origin
        $r.Headers['Access-Control-Allow-Private-Network'] = 'true'
        $r.Headers['Vary'] = 'Origin'
    }
    $r.Headers['Cache-Control'] = 'no-store'
    $r.ContentType = "$kind; charset=utf-8"
    $bytes = [Text.Encoding]::UTF8.GetBytes($body)
    if ($code -ne 204) { $r.ContentLength64 = $bytes.Length; $r.OutputStream.Write($bytes, 0, $bytes.Length) }
    $r.Close()
}

function Receive-Request($context) {
    $q = $context.Request
    $what = $q.Url.AbsolutePath.Trim('/')
    $origin = $q.Headers['Origin']
    $post = $q.HttpMethod -eq 'POST'
    # Other sites and other names for this computer get nothing
    if ($q.UserHostName -ne "localhost:$Port") { return Send-Reply $context 403 }
    $cinema = $origin -and $Pages -ccontains $origin
    $ours = -not $origin -or $origin -ceq $Ourselves
    if ($q.HttpMethod -eq 'OPTIONS') { return Send-Reply $context $(if ($cinema) { 204 } else { 403 }) }
    if (-not $post -and $what -eq 'twitch.html' -and -not $origin) {
        return Send-Reply $context 200 ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'twitch.html'))) 'text/html'
    }

    if ($q.ContentLength64 -gt 100000) { return Send-Reply $context 413 }
    $body = ''
    if ($q.HasEntityBody) { $body = (New-Object IO.StreamReader($q.InputStream, [Text.Encoding]::UTF8)).ReadToEnd() }

    if ($cinema -and $what -eq 'hello') { return Send-Reply $context 200 $(if ($Browser) { 'midnight pier 1' } else { 'no browser' }) }
    if ($cinema -and $what -eq 'start' -and $post) {
        if (-not $Browser -or $body -cnotmatch '\A([a-z0-9_]{2,25}) (720|1080)\z') { return Send-Reply $context 400 }
        Start-Browser $Matches[1] ([int]$Matches[2])
        return Send-Reply $context 200 "$($now.n)"
    }

    if ($q.QueryString['n'] -ne "$($now.n)") { return Send-Reply $context 410 }
    if ($cinema) {
        $now.heard = Get-Date
        if (-not $post -and $what -in 'offer', 'state') { return Send-Reply $context 200 $now[$what] }
        if ($post -and $what -eq 'answer') { $now.answer = $body; return Send-Reply $context 204 }
        if ($post -and $what -eq 'stop') { Close-Browser; return Send-Reply $context 204 }
    }
    elseif ($ours) {
        if ($post -and $what -in 'offer', 'state') { $now[$what] = $body; return Send-Reply $context 204 }
        if (-not $post -and $what -eq 'answer') { return Send-Reply $context 200 $now.answer }
    }
    Send-Reply $context 404
}

$listener = New-Object Net.HttpListener
$listener.Prefixes.Add("$Ourselves/")
try { $listener.Start() } catch { Write-Host 'The helper is already running.'; Start-Sleep 4; exit }
if ($Browser) { Write-Host 'Twitch helper is on. Leave this window open while you play.' }
else { Write-Host 'Install Google Chrome first, then start this again.' }

try {
    $next = $listener.GetContextAsync()
    while ($true) {
        if ($next.Wait(500)) {
            $context = $next.Result
            $next = $listener.GetContextAsync()
            try { Receive-Request $context } catch { try { $context.Response.Abort() } catch { } }
        }
        if ($now.process -and ((Get-Date) - $now.heard).TotalSeconds -gt $Quiet) { Close-Browser }
    }
}
finally { Close-Browser; $listener.Stop() }
::::: twitch.html
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Twitch for the cinema</title>
<style>html, body, #player { margin: 0; width: 100%; height: 100%; background: #000; overflow: hidden; }</style>
</head>
<body>
<div id="player"></div>
<script src="https://player.twitch.tv/js/embed/v1.js"></script>
<script>
/*
  Runs in the hidden browser that the helper opens. Plays one channel in Twitch's own player and passes this page's picture
  and sound to the cinema page in the game, on the same computer. See README.md here.
*/
"use strict";
const q = new URLSearchParams(location.search), n = q.get("n"), channel = q.get("c");
const tell = (what, body) => fetch(`/${what}?n=${n}`, { method: "POST", body }).catch(() => {});
const wait = ms => new Promise(r => setTimeout(r, ms));
let sharing = false, over = false;

async function share() {
  if (sharing) return;
  sharing = true;
  try {
    const stream = await navigator.mediaDevices.getDisplayMedia({
      video: { frameRate: 60, width: innerWidth, height: innerHeight }, preferCurrentTab: true,
      audio: { suppressLocalAudioPlayback: true, echoCancellation: false, noiseSuppression: false, autoGainControl: false },
    });
    const peer = new RTCPeerConnection();
    for (const track of stream.getTracks()) {
      if (track.kind === "video") track.contentHint = "motion";
      const sender = peer.addTrack(track, stream);
      const settings = sender.getParameters();
      if (!settings.encodings?.length) settings.encodings = [{}];
      settings.encodings[0].maxBitrate = track.kind === "video" ? 12e6 : 192e3;
      await sender.setParameters(settings).catch(() => {});
    }
    // H.264 between browsers isn't blocked, and most computers have a chip for it.
    const video = peer.getTransceivers().find(x => x.sender.track.kind === "video");
    const codecs = RTCRtpReceiver.getCapabilities("video").codecs;
    video.setCodecPreferences([...codecs.filter(x => x.mimeType === "video/H264"), ...codecs.filter(x => x.mimeType !== "video/H264")]);

    const offer = await peer.createOffer();
    // Plain voice settings would make music mono.
    offer.sdp = offer.sdp.replace(/(a=fmtp:\d+ minptime=10;useinbandfec=1)/g, "$1;stereo=1;sprop-stereo=1;maxaveragebitrate=192000");
    await peer.setLocalDescription(offer);
    for (let i = 0; i < 20 && peer.iceGatheringState !== "complete"; i++) await wait(100);
    await tell("offer", JSON.stringify(peer.localDescription));
    for (;;) {
      const answer = await fetch(`/answer?n=${n}`).then(r => r.text());
      if (answer) { await peer.setRemoteDescription(JSON.parse(answer)); break; }
      await wait(200);
    }
    // How it's going, for looking into problems.
    setInterval(async () => {
      if (over) return;
      const all = [...(await peer.getStats()).values()], out = all.find(x => x.type === "outbound-rtp" && x.kind === "video");
      const from = player.getPlaybackStats();
      tell("state", `playing ${all.find(x => x.id === out?.codecId)?.mimeType} ${out?.frameWidth}x${out?.frameHeight} ${out?.framesPerSecond} fps ${out?.qualityLimitationReason} ${out?.powerEfficientEncoder ? "chip" : "no chip"}, Twitch ${from.videoResolution} ${from.fps} fps`);
    }, 5000);
  } catch (e) { tell("state", "error"); console.error(e); }
}

const stop = () => { over = true; tell("state", "offline"); };
const player = new Twitch.Player("player", { width: "100%", height: "100%", channel, parent: ["localhost"], autoplay: true, muted: false });
player.addEventListener(Twitch.Player.PLAYING, () => { tell("state", "playing"); share(); });
player.addEventListener(Twitch.Player.OFFLINE, stop);
player.addEventListener(Twitch.Player.ENDED, stop);
player.addEventListener("error", () => tell("state", "error"));
</script>
</body>
</html>
