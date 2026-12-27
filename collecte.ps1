# Prepare le fichier du jour (donnees\jour.json) lu par le telephone.
# Ouvre la page dans Edge sans fenetre, qui charge NOTAM et SUP AIP, puis verifie le resultat.
param([int]$Port = 8767, [int]$Essais = 3)
$ErrorActionPreference = 'Stop'
$sortie = Join-Path $PSScriptRoot 'donnees\jour.json'
$edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $edge) { throw 'Microsoft Edge est introuvable.' }
$avant = if (Test-Path $sortie) { [IO.File]::ReadAllBytes($sortie) } else { $null }

function Restore-Jour { if ($null -ne $avant) { [IO.File]::WriteAllBytes($sortie, $avant) } elseif (Test-Path $sortie) { Remove-Item $sortie } }

for ($n = 1; $n -le $Essais; $n++) {
    $debut = Get-Date
    $profil = Join-Path ([IO.Path]::GetTempPath()) ('carte-notam-' + [guid]::NewGuid().ToString('N'))
    $serveur = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy RemoteSigned -File `"$PSScriptRoot\serveur.ps1`" -Port $Port -SansNavigateur -Collecte"
    $nav = $null
    try {
        Start-Sleep 3
        $nav = Start-Process $edge -PassThru -ArgumentList "--headless=new --disable-gpu --no-first-run --user-data-dir=`"$profil`" http://localhost:$Port/?collecte=1"
        $fin = (Get-Date).AddMinutes(8)
        while ((Get-Date) -lt $fin) {
            Start-Sleep 2
            if ((Test-Path $sortie) -and (Get-Item $sortie).LastWriteTime -gt $debut) { break }
        }
        Start-Sleep 1
    }
    finally {
        if ($nav) { & taskkill.exe /PID $nav.Id /T /F | Out-Null }
        if (-not $serveur.HasExited) { Stop-Process -Id $serveur.Id -Force }
        Start-Sleep 1
        Remove-Item $profil -Recurse -Force -ErrorAction SilentlyContinue
    }
    if (-not (Test-Path $sortie) -or (Get-Item $sortie).LastWriteTime -le $debut) { Write-Host "Essai $n : pas de reponse."; continue }
    $j = [IO.File]::ReadAllText($sortie, [Text.Encoding]::UTF8) | ConvertFrom-Json
    if ($j.echec -or @($j.notams).Count -lt 50) { Write-Host "Essai $n : echec. $($j.echec)"; Restore-Jour; if ($n -lt $Essais) { Start-Sleep 120 }; continue } # laisse souffler SOFIA
    if (-not $j.complet -and $n -lt $Essais) { Write-Host "Essai $n : incomplet, nouvel essai."; continue }
    Write-Host "Fichier du jour pret : $($j.jour), $(@($j.notams).Count) elements, complet : $($j.complet)."
    exit 0
}
Write-Host 'Mise a jour impossible : le dernier fichier valable est conserve.'
exit 1