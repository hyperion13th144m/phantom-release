<#
.SYNOPSIS
    phantom を Docker Desktop で起動・停止する。

.DESCRIPTION
    docker-compose.yml に docker-compose.docker-desktop.yml を重ね、.env.cifs があれば
    docker-compose.cifs.yml（電子データを SMB 共有から読む）も重ねて docker compose を呼ぶ。
    Docker Desktop が動いていなければ起動して、使えるようになるまで待つ。
    手順は docs\windows-docker-desktop-production.md を参照。

      up       起動する（コマンドを省いたときもこれ）
      down     止める（ボリュームは残る）
      update   イメージを取り直して起動し直す
      ps       コンテナの状態を見る
      logs     ログを追う（logs navi のようにサービスを指定できる）
      config   重ねた結果の compose を表示する

.EXAMPLE
    scripts\windows\phantom-docker.cmd up

.EXAMPLE
    scripts\windows\phantom-docker.cmd logs navi
#>
param(
    [Parameter(Position = 0)]
    [ValidateSet('up', 'down', 'update', 'ps', 'logs', 'config')]
    [string]$Command = 'up',

    [Parameter(Position = 1, ValueFromRemainingArguments = $true)]
    [string[]]$Rest = @()
)

$ErrorActionPreference = 'Stop'

function Test-Docker {
    # Windows PowerShell 5.1 ではネイティブの stderr をリダイレクトすると例外になるので cmd に任せる
    cmd /c 'docker info >nul 2>&1'
    return $LASTEXITCODE -eq 0
}

function Wait-Docker {
    if (Test-Docker) { return }
    Write-Host 'Docker Desktop を起動する'
    cmd /c 'docker desktop start >nul 2>&1'  # Docker Desktop 4.37 以降のコマンド
    if ($LASTEXITCODE -ne 0) {
        Start-Process (Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe')
    }
    $deadline = (Get-Date).AddMinutes(3)
    while (-not (Test-Docker)) {
        if ((Get-Date) -gt $deadline) { throw 'Docker Desktop が 3 分たっても使えるようにならない' }
        Start-Sleep -Seconds 3
    }
}

$root = Resolve-Path (Join-Path $PSScriptRoot '..\..')
Set-Location $root

if (-not (Test-Path '.env.docker')) {
    throw '.env.docker が無い。.env.docker.sample をコピーして編集する'
}

$compose = @('compose', '-f', 'docker-compose.yml', '-f', 'docker-compose.docker-desktop.yml')
$envFiles = @('--env-file', '.env.docker')
if (Test-Path '.env.cifs') {
    $compose += @('-f', 'docker-compose.cifs.yml')
    $envFiles += @('--env-file', '.env.cifs')
    # CIFS のボリュームに置き換わるので使わないが、docker-compose.yml が参照している
    $env:PHANTOM_SRC_DIR = '/unused'
}
# 文書ストアは名前付きボリューム（phantom_phantom-data）なので使わないが、docker-compose.yml が参照している
$env:PHANTOM_DATA_DIR = '/unused'
$compose += $envFiles

# config は compose ファイルを読むだけなので Docker Desktop が無くても動く
if ($Command -ne 'config') { Wait-Docker }

switch ($Command) {
    'up' {
        & docker @compose up -d @Rest
        if ($LASTEXITCODE -eq 0) { & docker @compose ps }
    }
    'down' { & docker @compose down @Rest }
    'update' {
        & docker @compose pull @Rest
        if ($LASTEXITCODE -eq 0) { & docker @compose up -d --remove-orphans }
    }
    'ps' { & docker @compose ps @Rest }
    'logs' { & docker @compose logs -f --tail=100 @Rest }
    'config' { & docker @compose config @Rest }
}
exit $LASTEXITCODE
