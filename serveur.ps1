# Serveur local de Carte NOTAM. Accessible uniquement depuis ce PC (localhost).
# Il sert la page et relaie les demandes de NOTAM vers SOFIA-Briefing,
# car un navigateur ne peut pas interroger SOFIA directement depuis une autre page.
param([int]$Port = 8765, [switch]$SansNavigateur, [switch]$Collecte)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Net.ServicePointManager]::Expect100Continue = $false
Add-Type -AssemblyName System.Web

$Sofia = 'https://sofia-briefing.aviation-civile.gouv.fr/sofia'
$Firs  = 'LFFF', 'LFBB', 'LFEE', 'LFMM', 'LFRR'

function Send-Reply($ctx, [int]$status, [string]$type, [byte[]]$bytes) {
    $ctx.Response.StatusCode = $status
    $ctx.Response.ContentType = $type
    $ctx.Response.Headers['Cache-Control'] = 'no-store'
    $ctx.Response.ContentLength64 = $bytes.Length
    if ($ctx.Request.HttpMethod -ne 'HEAD') { $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length) }
    $ctx.Response.OutputStream.Close()
}

function Send-Failure($ctx, [int]$status, [string]$message) {
    $json = @{ erreur = $message } | ConvertTo-Json -Compress
    Send-Reply $ctx $status 'application/json; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes($json))
}

function Read-AllBytes($stream) {
    $ms = New-Object IO.MemoryStream
    $stream.CopyTo($ms)
    return , $ms.ToArray()
}

# SOFIA exige une session anonyme : on ouvre une page publique pour l'obtenir.
$script:Cookies = $null
function Open-SofiaSession {
    $script:Cookies = New-Object Net.CookieContainer
    $req = [Net.HttpWebRequest]::Create('https://sofia-briefing.aviation-civile.gouv.fr/sofia/pages/notamsearchaero.html')
    $req.CookieContainer = $script:Cookies
    $req.UserAgent = 'CarteNOTAM/1.0 (usage personnel)'
    $req.Timeout = 30000
    $req.GetResponse().Close()
}

function Invoke-Sofia($pairs) {
    if ($null -eq $script:Cookies) { Open-SofiaSession }
    $r = Send-SofiaRequest $pairs
    if ($r.Status -eq 500 -and [Text.Encoding]::UTF8.GetString($r.Bytes) -match 'refresh') {
        Open-SofiaSession
        $r = Send-SofiaRequest $pairs
    }
    return $r
}

function Send-SofiaRequest($pairs) {
    $body = ($pairs | ForEach-Object {
        [Uri]::EscapeDataString($_[0]) + '=' + [Uri]::EscapeDataString([string]$_[1])
    }) -join '&'
    $data = [Text.Encoding]::UTF8.GetBytes($body)
    $req = [Net.HttpWebRequest]::Create($Sofia)
    $req.CookieContainer = $script:Cookies
    $req.Method = 'POST'
    $req.ContentType = 'application/x-www-form-urlencoded; charset=UTF-8'
    $req.Accept = 'application/json'
    $req.UserAgent = 'CarteNOTAM/1.0 (usage personnel)'
    $req.Timeout = 90000
    $req.ReadWriteTimeout = 90000
    $req.ContentLength = $data.Length
    $out = $req.GetRequestStream(); $out.Write($data, 0, $data.Length); $out.Close()
    try { $res = $req.GetResponse() }
    catch [Net.WebException] {
        if ($null -eq $_.Exception.Response) { throw }
        $res = $_.Exception.Response
    }
    try { return @{ Status = [int]$res.StatusCode; Bytes = (Read-AllBytes $res.GetResponseStream()) } }
    finally { $res.Close() }
}

# Lit une page publique (SIA ou fichier des zones publiees) et renvoie ses octets.
function Get-Public([string]$url) {
    $req = [Net.HttpWebRequest]::Create($url)
    $req.UserAgent = 'CarteNOTAM/1.0 (usage personnel)'
    $req.AutomaticDecompression = 'GZip, Deflate'
    $req.Timeout = 60000
    $res = $req.GetResponse()
    try { return , (Read-AllBytes $res.GetResponseStream()) } finally { $res.Close() }
}
$ZonesPubliees = 'https://raw.githubusercontent.com/kanapitsas/sia-vfr/main/sia.txt'
$Sia = 'https://www.sia.aviation-civile.gouv.fr/documents'
$Fichiers = @{
    '/' = 'index.html', 'text/html; charset=utf-8'
    '/index.html' = 'index.html', 'text/html; charset=utf-8'
    '/sup.js' = 'sup.js', 'text/javascript; charset=utf-8'
    '/sw.js' = 'sw.js', 'text/javascript; charset=utf-8'
    '/manifest.webmanifest' = 'manifest.webmanifest', 'application/manifest+json'
    '/icone-192.png' = 'icone-192.png', 'image/png'
    '/icone-512.png' = 'icone-512.png', 'image/png'
    '/donnees/jour.json' = 'donnees\jour.json', 'application/json; charset=utf-8'
}

# PDF du jour, sur ce PC seulement. La page depose ses donnees, Edge sans fenetre imprime pdf.html.
# pdf.js et pdf.html ne sont pas publies : le PDF contient la carte OACI (licence IGN).
$AvecPdf = (Test-Path (Join-Path $PSScriptRoot 'pdf.js')) -and (Test-Path (Join-Path $PSScriptRoot 'pdf.html'))
$FichiersPdf = @{
    '/pdf.js' = 'pdf.js', 'text/javascript; charset=utf-8'
    '/pdf/page.html' = 'pdf.html', 'text/html; charset=utf-8'
    '/pdf/index.html' = 'index.html', 'text/html; charset=utf-8'
    '/pdf/sup.js' = 'sup.js', 'text/javascript; charset=utf-8'
}
$script:Pdf = @{ Etat = 'aucun'; Donnees = $null; Chemin = ''; Debut = (Get-Date); Fin = $null; Erreur = ''; Profil = '' }

function Send-Json($ctx, [int]$status, $objet) {
    Send-Reply $ctx $status 'application/json; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes(($objet | ConvertTo-Json -Compress)))
}

function Start-Pdf($ctx) {
    if ($script:Pdf.Etat -eq 'encours') { Update-Pdf }
    if ($script:Pdf.Etat -eq 'encours') { Send-Failure $ctx 409 'un PDF est deja en cours de creation'; return }
    $nom = [string]$ctx.Request.QueryString['nom']; $jour = [string]$ctx.Request.QueryString['jour']
    if ($nom -notmatch '^[A-Za-z]{4,10}$' -or $jour -notmatch '^\d{4}-\d\d-\d\d$') { Send-Failure $ctx 400 'Demande invalide'; return }
    $edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $edge) { Send-Failure $ctx 500 'Microsoft Edge est introuvable'; return }
    $dossier = Join-Path $PSScriptRoot 'PDF'
    New-Item -ItemType Directory -Force $dossier | Out-Null
    # Profils d'Edge laisses par les PDF precedents
    Get-ChildItem ([IO.Path]::GetTempPath()) -Directory -Filter 'carte-notam-pdf-*' | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    $script:Pdf = @{
        Etat = 'encours'; Donnees = (Read-AllBytes $ctx.Request.InputStream); Debut = (Get-Date); Fin = $null; Erreur = ''
        Chemin = Join-Path $dossier ("Carte NOTAM $nom $jour " + (Get-Date).ToString("HH'h'mm'm'ss") + '.pdf')
        Profil = Join-Path ([IO.Path]::GetTempPath()) ('carte-notam-pdf-' + [guid]::NewGuid().ToString('N'))
    }
    Start-Process $edge -ArgumentList "--headless=new --disable-gpu --no-first-run --user-data-dir=`"$($script:Pdf.Profil)`" --no-pdf-header-footer --virtual-time-budget=240000 --print-to-pdf=`"$($script:Pdf.Chemin)`" http://localhost:$Port/pdf/page.html"
    Send-Json $ctx 202 @{ etat = 'encours' }
}

# Le PDF est pret quand la page a fini et qu'Edge a relache le fichier
function Update-Pdf {
    $p = $script:Pdf
    if ($p.Etat -ne 'encours') { return }
    $libre = $false
    if (Test-Path -LiteralPath $p.Chemin) {
        try { $h = [IO.File]::Open($p.Chemin, 'Open', 'Read', 'None'); $libre = $h.Length -gt 0; $h.Close() } catch { }
    }
    if ($p.Fin -and $p.Fin.erreur) { $p.Erreur = [string]$p.Fin.erreur }
    elseif ($libre -and -not $p.Fin) { $p.Erreur = 'la page n''a pas eu le temps de se terminer' }
    elseif (((Get-Date) - $p.Debut).TotalMinutes -gt 4) { $p.Erreur = 'delai depasse' }
    elseif ($libre) { $p.Etat = 'pret'; $p.Donnees = $null; return }
    else { return }
    if ($libre) { Remove-Item -LiteralPath $p.Chemin -ErrorAction SilentlyContinue }
    $p.Etat = 'erreur'; $p.Donnees = $null
}

# Traite les adresses du PDF ; renvoie $true si la demande est servie
function Invoke-Pdf($ctx, [string]$path) {
    $methode = $ctx.Request.HttpMethod
    if ($methode -eq 'POST' -and ($path -eq '/api/pdf' -or $path -eq '/api/pdf/fin')) {
        # Seule l'application elle-meme peut lancer un PDF, pas un autre site ouvert dans le navigateur
        if ($ctx.Request.Headers['Origin'] -ne "http://localhost:$Port") { Send-Failure $ctx 403 'Refuse'; return $true }
        if ($path -eq '/api/pdf') { Start-Pdf $ctx; return $true }
        $script:Pdf.Fin = [Text.Encoding]::UTF8.GetString((Read-AllBytes $ctx.Request.InputStream)) | ConvertFrom-Json
        Send-Json $ctx 200 @{ ok = $true }; return $true
    }
    if ('GET', 'HEAD' -notcontains $methode) { return $false }
    if ($FichiersPdf.ContainsKey($path)) {
        Send-Reply $ctx 200 $FichiersPdf[$path][1] ([IO.File]::ReadAllBytes((Join-Path $PSScriptRoot $FichiersPdf[$path][0]))); return $true
    }
    if ($path -eq '/' -or $path -eq '/index.html') {
        $page = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'index.html'), [Text.Encoding]::UTF8).Replace('</body>', '<script src="pdf.js"></script></body>')
        Send-Reply $ctx 200 'text/html; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes($page)); return $true
    }
    if ($path -eq '/pdf/donnees/jour.json') {
        if ($null -eq $script:Pdf.Donnees) { Send-Failure $ctx 404 'Introuvable' } else { Send-Reply $ctx 200 'application/json; charset=utf-8' $script:Pdf.Donnees }
        return $true
    }
    if ($path -eq '/api/pdf/etat') {
        Update-Pdf; $p = $script:Pdf
        $r = @{ etat = $p.Etat; erreur = $p.Erreur; secondes = [int]((Get-Date) - $p.Debut).TotalSeconds }
        if ($p.Etat -eq 'pret') { $r.chemin = $p.Chemin; $r.mo = [math]::Round((Get-Item -LiteralPath $p.Chemin).Length / 1MB, 1); $r.zones = $p.Fin.zones; $r.rates = $p.Fin.rates }
        Send-Json $ctx 200 $r; return $true
    }
    if ($path -eq '/api/pdf/fichier') {
        if ($script:Pdf.Etat -ne 'pret' -or -not (Test-Path -LiteralPath $script:Pdf.Chemin)) { Send-Failure $ctx 404 'Introuvable'; return $true }
        $ctx.Response.Headers['Content-Disposition'] = 'inline; filename="' + [IO.Path]::GetFileName($script:Pdf.Chemin) + '"'
        Send-Reply $ctx 200 'application/pdf' ([IO.File]::ReadAllBytes($script:Pdf.Chemin)); return $true
    }
    return $false
}

$listener = New-Object Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")
try { $listener.Start() }
catch {
    Write-Host "Impossible de demarrer sur le port $Port. L'application est peut-etre deja ouverte."
    if (-not $SansNavigateur) { Start-Process "http://localhost:$Port/?auto=1"; Start-Sleep 5 }
    exit 1
}

Write-Host "Carte NOTAM : http://localhost:$Port/"
Write-Host "Laissez cette fenetre ouverte. Fermez-la pour arreter l'application."
if (-not $SansNavigateur) { Start-Process "http://localhost:$Port/?auto=1" }

while ($listener.IsListening) {
    $ctx = $listener.GetContext()
    try {
        $path = $ctx.Request.Url.AbsolutePath
        # Mise a jour quotidienne : la page remet ici le resultat, ecrit dans donnees\jour.json
        if ($Collecte -and $path -eq '/api/jour' -and $ctx.Request.HttpMethod -eq 'POST') {
            $dossier = Join-Path $PSScriptRoot 'donnees'
            New-Item -ItemType Directory -Force $dossier | Out-Null
            [IO.File]::WriteAllBytes((Join-Path $dossier 'jour.json'), (Read-AllBytes $ctx.Request.InputStream))
            Send-Reply $ctx 200 'text/plain' ([Text.Encoding]::ASCII.GetBytes('ok'))
            continue
        }
        if ($AvecPdf -and -not $Collecte -and (Invoke-Pdf $ctx $path)) { continue }
        if ('GET', 'HEAD' -notcontains $ctx.Request.HttpMethod) { Send-Failure $ctx 405 'Methode refusee'; continue }

        if ($Fichiers.ContainsKey($path)) {
            $f = Join-Path $PSScriptRoot $Fichiers[$path][0]
            if (Test-Path $f) { Send-Reply $ctx 200 $Fichiers[$path][1] ([IO.File]::ReadAllBytes($f)) } else { Send-Failure $ctx 404 'Introuvable' }
            continue
        }
        if ($path -eq '/api/sup/liste') { Send-Reply $ctx 200 'text/html; charset=utf-8' (Get-Public "$Sia/supaip/aip/id/6"); continue }
        if ($path -eq '/api/sup/pdf') {
            $id = [string]$ctx.Request.QueryString['id']
            if ($id -notmatch '^\d{1,12}$') { Send-Failure $ctx 400 'Numero invalide'; continue }
            Send-Reply $ctx 200 'application/pdf' (Get-Public "$Sia/download/f/d/$id/")
            continue
        }
        if ($path -eq '/api/zones-publiees') { Send-Reply $ctx 200 'text/plain; charset=utf-8' (Get-Public $ZonesPubliees); continue }
        if ($path -ne '/api/zones' -and $path -ne '/api/aerodromes') { Send-Failure $ctx 404 'Introuvable'; continue }

        $q = [Web.HttpUtility]::ParseQueryString($ctx.Request.Url.Query)
        if ($q['debut'] -notmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d$' -or $q['duree'] -notmatch '^(([0-8]\d|9[0-5])[0-5]\d|9600)$') { # SOFIA accepte 96 heures au plus
            Send-Failure $ctx 400 'Date ou duree invalide'; continue
        }
        $inv = [Globalization.CultureInfo]::InvariantCulture
        $debut = [datetime]::ParseExact($q['debut'], "yyyy-MM-dd'T'HH:mm", $inv)

        $pairs = @(
            , @('valid_from', $debut.ToString("yyyy-MM-dd'T'HH:mm':00Z'", $inv))
            , @('duration', $q['duree'])
            , @('traffic', 'VI')
            , @('isFromSofia', 'true')
            , @('typeVol', '')
            , @('departure_date', $debut.ToString('dd-MM-yyyy', $inv))
            , @('departure_time', $debut.ToString('HHmm', $inv))
            , @('lang', 'fr')
            , @('routeVal', 'false')
            , @('uuid', [guid]::NewGuid().ToString())
        )
        if ($path -eq '/api/zones') {
            $op = 'postAreaPibRequest'
            $pairs += , @('fl_lower', '0')
            $pairs += , @('fl_upper', '999')
            foreach ($f in $Firs) { $pairs += , @('fir[]', $f) }
        }
        else {
            $op = 'postAeroPibRequest'
            $codes = @(([string]$q['codes']).ToUpper() -split ',' | Where-Object { $_ -match '^[A-Z]{4}$' } | Select-Object -Unique)
            if ($codes.Count -eq 0 -or $codes.Count -gt 30) { Send-Failure $ctx 400 'Indiquez entre 1 et 30 codes OACI'; continue }
            foreach ($c in $codes) { $pairs += , @('aero[]', $c) }
        }
        $pairs += , @(':operation', $op)
        $pairs += , @('operation', $op)

        Write-Host ("{0:HH:mm:ss} demande {1}" -f (Get-Date), $path)
        $r = Invoke-Sofia $pairs
        if ($r.Status -ge 400) {
            $detail = [Text.Encoding]::UTF8.GetString($r.Bytes)
            Write-Host "  SOFIA a repondu $($r.Status) : $($detail.Substring(0, [Math]::Min(400, $detail.Length)))"
        }
        # Apres une erreur de SOFIA, la prochaine tentative repart avec une session neuve
        if ($r.Status -ge 500) { $script:Cookies = $null }
        Send-Reply $ctx $r.Status 'application/json; charset=utf-8' $r.Bytes
    }
    catch {
        Write-Host "Erreur : $($_.Exception.Message)"
        $script:Cookies = $null
        try { Send-Failure $ctx 502 "service officiel injoignable : $($_.Exception.Message)" } catch { }
    }
}
