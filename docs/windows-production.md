# 本番環境のセットアップ（Windows ネイティブ）

Windows で Docker Desktop・WSL を使わずに phantom を動かす。phantom のサービス（queen・mona・skull・navi・fox・joker）は
Python と Node をそのまま動かし、[phantom-launcher](https://github.com/hyperion13th144m/phantom/blob/main/scripts/launcher/README.md) がまとめて起動・停止する。
Elasticsearch と nginx は Windows 版を入れて、自分で起動する。

Linux + Docker で動かす場合は [本番環境のセットアップ（Linux + Docker）](docker-production.md)、
Windows の Docker Desktop で動かす場合は [本番環境のセットアップ（Windows + Docker Desktop）](windows-docker-desktop-production.md)、
Windows の実機で確かめた結果（時間・メモリ・Linux との出力の比較）は [Windows ネイティブの動作確認](windows-native.md) を参照。

## 自動セットアップ（scripts\windows\setup.ps1）

下の 1〜5 と 8 は、`scripts\windows\setup.ps1` がまとめて行う。何度実行してもよい（済んでいる手順は飛ばす）。
**2026-10-21 時点で、setup.ps1 は Windows 実機ではまだ流していない**（Linux の pwsh で構文と `.env` の書き換えだけ確かめた）。
うまくいかないときは、下の手順を手で行う。

```powershell
winget install Git.Git            # clone 用（入っていなければ）
git clone https://github.com/hyperion13th144m/phantom.git
cd phantom
powershell -ExecutionPolicy Bypass -File scripts\windows\setup.ps1 `
    -SrcDir \\fileserver\share\jpo-efiling -DstDir D:\phantom\data -ConfigureSystem -RegisterTask
uv run phantom-launcher check     # 6. 準備ができているか
uv run phantom-launcher up --console
```

| 手順 | やること |
| --- | --- |
| 前提ソフト | uv・Node.js LTS・tesseract（UB Mannheim）が無ければ winget で入れる |
| OCR の学習データ | tessdata_fast 4.1.0 の jpn・eng・osd を GitHub から取り、sha256 を確かめて `PHANTOM_HOME\tools\tessdata` に置く（navi のイメージに入っているものと同じファイル） |
| Elasticsearch | `elasticsearch-<版>-windows-x86_64.zip` を取り（sha512 を確かめる）、`PHANTOM_HOME\tools` に展開、analysis-icu・analysis-kuromoji を入れ、`elasticsearch.yml` とヒープ（既定 4g、`-EsHeap 2g` で変える）を書く。データは版をまたいで残るよう `PHANTOM_HOME\elasticsearch` に置く。版は既定で Linux のイメージ（`infra\es\Dockerfile`）と同じ |
| nginx | zip を取って展開し、`infra\nginx\nginx.windows.conf` を `conf\nginx.conf` に置く（実行のたびに置き直す） |
| `.env` | 無ければ `.env.windows.sample` から作る。ツールの場所（`TESSERACT_CMD`・`TESSDATA_PREFIX`・`PHANTOM_ES_HOME`・`PHANTOM_NGINX_HOME`）、`WHITE_LIST_PATH`、`-SrcDir`/`-DstDir`/`-HtmlSrcDir` で渡した値だけを書き換え、ほかの行は触らない |
| `phantom-launcher.toml` | 無ければひな形から作る。Elasticsearch と nginx も launcher が起動・停止する（`.env` の `PHANTOM_LAUNCH_ELASTICSEARCH`・`PHANTOM_LAUNCH_NGINX`）ので、8 の別タスクは要らない |
| ビルド | `uv sync --all-packages`、fox の型定義の生成（`uv run phantom-fox-types`）、fox（`FOX_BASE_PATH=/fox`）と joker の `npm ci` と `npm run build` |
| `-ConfigureSystem` | `DST_DIR` と `PHANTOM_HOME` を Defender のスキャン対象から外し、長いパスを有効にする（管理者権限を求めるウィンドウが開く） |
| `-RegisterTask` | ログオン時に `phantom-launcherw up` を起動するタスクを登録する |

ほかのオプション: `-SkipPrerequisites`・`-SkipElasticsearch`・`-SkipNginx`・`-SkipBuild`、`-EsVersion`・`-NginxVersion`、`-ToolsDir`。
自分で入れた Elasticsearch・nginx を使い続けるなら `-SkipElasticsearch -SkipNginx` を付ける。
launcher が動いている間は（ビルドがファイルを掴まれて失敗するので）止めるよう求めてくる。

以下は手で入れる場合の手順と、setup.ps1 が何をしているかの説明。

## 前提

| 項目 | 目安 |
| --- | --- |
| OS | Windows 11（Windows 11 Pro で確認） |
| CPU | 6 コア程度（Intel Core i5-9400F で確認） |
| メモリ | **32 GB で確認**。16 GB でも動く見込み（下の「メモリの見積もり」） |
| ディスク | 文書ストア（文書1件あたり数百 KB〜数 MB）+ ES のインデックス + モデルのキャッシュ数 GB。文書ストアはローカルディスクに置く |
| 元データ | ローカルディスクかネットワークドライブ（UNC パスで指定） |
| 動かし方 | Windows にログオンしている間だけ（タスクスケジューラの「ログオン時」で起動）。Windows サービスにはしない |

### メモリの見積もり

Docker の `mem_limit` に相当する保護は無いので、足りなくなるとほかのアプリも含めて遅くなる。
2026-10-19 に、元データ約 700 件（取り込まれるのは約 190 件）を全件取り込んだときの実測:

| プロセス | 目安 |
| --- | --- |
| queen | 起動すると裏でモデルを読み、待機中から 3.3 GB 前後。joker で画像のセマンティック検索をすると 1 GB 強増える |
| navi | 0.5 GB 前後（XSLT の JVM・画像変換のワーカー・tesseract を含む） |
| Elasticsearch | ヒープ 4 GB のとき 4.7 GB |
| mona・skull・fox・joker・nginx | 各 50〜120 MB |
| **合計のピーク** | **約 10 GB**（ES ヒープ 4 GB） |

16 GB の機械では ES のヒープを 2 GB にする（下の「3. Elasticsearch」）。

## 1. インストールするもの

PowerShell で（winget が無ければ各サイトのインストーラーで入れる）:

```powershell
winget install Git.Git
winget install astral-sh.uv
winget install OpenJS.NodeJS.LTS
winget install UB-Mannheim.TesseractOCR
```

| もの | 注意 |
| --- | --- |
| Git for Windows | clone に使う（fox の型定義の生成は Python に移したので Git Bash は要らない） |
| uv | Python は **3.14**（リポジトリの `.python-version`）。uv が自動で入れて選ぶので、Python を別に入れる必要は無い |
| Node.js（LTS） | fox・joker のビルドと実行 |
| tesseract | UB Mannheim 版（5.5.0 で確認）。インストール時に「Additional language data」で **Japanese** を選ぶ。PATH には入らないので `.env` の `TESSERACT_CMD` で場所を指定する。学習データは「5. phantom を用意する」で Linux と同じものに差し替える |
| Elasticsearch 9.x | [elastic.co](https://www.elastic.co/downloads/elasticsearch) から Windows 版の zip を落として展開する（例: `D:\elasticsearch`）。JDK は同梱 |
| nginx | [nginx.org](https://nginx.org/en/download.html) から Windows 版の zip を落として展開する（例: `D:\nginx`） |

インストールしたら、PATH を読み直すために PowerShell を開き直す。

## 2. Windows の設定

- **Windows Defender のスキャン対象から、文書ストア（`DST_DIR`）を外す。** 小さいファイルを大量に書くので、
  外さないと遅くなり、rename・削除がスキャン中のロックで失敗することもある。管理者の PowerShell で:

  ```powershell
  Add-MpPreference -ExclusionPath D:\phantom\data
  ```

- **長いパスを有効にする**（HTML の元データはファイル名が全角で 80〜100 文字ある）。管理者の PowerShell で:

  ```powershell
  New-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem" -Name LongPathsEnabled -Value 1 -PropertyType DWORD -Force
  ```

- **WSL や Docker Desktop で phantom（compose）を動かしているなら止める。** 8080 などのポートを取り合い、
  nginx が `bind() ... failed (10013)` で起動しない（`wsl --terminate <ディストリビューション>`）
- **ほかの機械から見せる場合は、nginx のポート（既定 8080）だけをファイアウォールで許可する。**
  phantom の各サービスと Elasticsearch は 127.0.0.1 で待ち受けるので、外には出ない

## 3. Elasticsearch

マッピングが使うプラグインを入れる（`<ES>` は展開した場所）:

```powershell
cd D:\elasticsearch
bin\elasticsearch-plugin install analysis-icu
bin\elasticsearch-plugin install analysis-kuromoji
```

`config\elasticsearch.yml` の末尾に、Linux の compose と同じ設定を足す。何も書かずに起動すると、ES 9 は
HTTPS と自動生成のパスワードを有効にするため、`http://127.0.0.1:9200` からつながらない。

```yaml
discovery.type: single-node
xpack.security.enabled: false
network.host: 127.0.0.1      # 自分の機械からだけ
```

ヒープは `config\jvm.options.d\heap.options` を作って指定する（32 GB の機械なら 4 GB、16 GB なら 2 GB）:

```text
-Xms4g
-Xmx4g
```

起動と確認:

```powershell
bin\elasticsearch.bat                       # このコンソールで動き続ける（Ctrl+C で止まる）
curl.exe http://127.0.0.1:9200              # 別のコンソールから。JSON が返れば OK
```

インデックス（`documents` / `images`）は、navi が取り込みの最初にリポジトリの `infra\es` のマッピングから自動で作る。
ES が起動していなければ、navi は取り込みの最初に `NAVI_ES_WAIT_TIMEOUT`（既定 60 秒）まで待ってから失敗する。

## 4. nginx

リポジトリの `infra\nginx\nginx.windows.conf` を `<nginx>\conf\nginx.conf` に上書きコピーする
（上流をサービス名ではなく `127.0.0.1:<ポート>` で書いたもの。clone した後の手順なので、5 のあとでよい）。
待ち受けるポートは既定 8080 で、変えるなら `listen` の行を直す。

```powershell
copy <リポジトリ>\infra\nginx\nginx.windows.conf D:\nginx\conf\nginx.conf
cd D:\nginx
start nginx                 # 裏で動く
.\nginx.exe -s reload       # 設定を読み直す
.\nginx.exe -s quit         # 止める
```

## 5. phantom を用意する

```powershell
git clone https://github.com/hyperion13th144m/phantom.git
cd phantom
uv sync --all-packages
```

**fox の型定義を生成する。** fox は文書 JSON の型定義をリポジトリの XSL から生成して使う（git 管理外）。
リポジトリ直下で（Node が要る）:

```powershell
uv run phantom-fox-types
```

**fox と joker をビルドする。** fox は `FOX_BASE_PATH=/fox` を付けてビルドする。nginx が `/fox/` を fox に渡すので、
付けないと fox のページがすべて 404 になる（Docker のイメージはビルド引数で同じ値を渡している）。

```powershell
cd services\fox;   npm ci; $env:FOX_BASE_PATH='/fox'; npm run build; Remove-Item Env:FOX_BASE_PATH; cd ..\..
cd services\joker; npm ci; npm run build; cd ..\..
```

**設定ファイルを作る。**

```powershell
copy .env.windows.sample .env
copy scripts\launcher\phantom-launcher.sample.toml phantom-launcher.toml
```

`.env` の次の項目を自分の環境に合わせる。ほかの項目と既定値は [.env.windows.sample](https://github.com/hyperion13th144m/phantom/blob/main/.env.windows.sample) と `.env.sample` のコメントを参照。
値は引用符なしでそのまま書く（バックスラッシュのエスケープは不要）。

| 変数 | 説明 |
| --- | --- |
| `SRC_DIR` | 電子データの場所。ネットワークドライブはドライブレターではなく UNC（`\\fileserver\share\...`）で書く（ログオン直後はドライブレターの再接続が遅れて見えないことがある）。navi は下を再帰的にたどるので、作業用のフォルダ（展開結果・ダミー）を含まない場所にする |
| `CENDRILLON_SRC_DIR` | XML が無く HTML + 画像しか残っていない文書の場所。無ければ `SRC_DIR` と同じでよい |
| `DST_DIR` | 文書ストア。ローカルディスクに置き、Defender のスキャン対象から外す |
| `PHANTOM_HOME` | 取り込みの履歴・skull の DB などの置き場所。省略時は `%LOCALAPPDATA%\phantom` |
| `WHITE_LIST_PATH` | リポジトリの `infra\whitelist\white-list.json` の絶対パス |
| `TESSERACT_CMD` | `tesseract.exe` の場所（既定のインストール先なら `C:\Program Files\Tesseract-OCR\tesseract.exe`） |
| `TESSDATA_PREFIX` | 下の学習データを置いたディレクトリ |
| `ES_URL` | `http://127.0.0.1:9200` |
| `PHANTOM_PUBLIC_URL` | ブラウザから見える nginx の URL（既定 `http://localhost:8080`）。joker が fox へのリンクを組み立てるのに使う |

各サービスの待ち受け先と、サービス同士の URL は `127.0.0.1` で書いてある（`localhost` は Windows では `::1` に
解決されることがあり、127.0.0.1 で待ち受けるサービスにつながらない）。ひな形のまま変えなくてよい。

**OCR の学習データを Linux と同じにする。** UB Mannheim のインストーラーが入れる `jpn.traineddata`（約 14 MB）は、
Linux のイメージ（Debian の `tesseract-ocr-jpn` = tessdata_fast 4.1.0、約 2.4 MB）と別物で、OCR の結果が大きく変わり、
遅さも約 2 倍になる。Linux と同じ tessdata_fast 4.1.0 を置き、`.env` の `TESSDATA_PREFIX` で指す。
GitHub の `https://github.com/tesseract-ocr/tessdata_fast/raw/4.1.0/<jpn|eng|osd>.traineddata` が
navi のイメージに入っているものと sha256 まで同じ（2026-10-21 に確認）なので、ここから落とせばよい:

```powershell
mkdir D:\phantom\tessdata
foreach ($l in "jpn","eng","osd") { curl.exe -L -o D:\phantom\tessdata\$l.traineddata https://github.com/tesseract-ocr/tessdata_fast/raw/4.1.0/$l.traineddata }
```

Docker が使える機械（WSL の中など）なら、イメージから取り出してもよい:

```bash
docker run --rm -v "$PWD/tessdata:/out" --entrypoint sh ghcr.io/hyperion13th144m/phantom-navi:main \
  -c 'cp /usr/share/tesseract-ocr/5/tessdata/{jpn,eng,osd}.traineddata /out/'
```

取り出した `tessdata` の中身を Windows 側（例: `D:\phantom\tessdata`）にコピーする。
sha256 は jpn `1f5de923…b91b4d`、eng `7d4322bd…7170b2`（2026-10-19 の `:main`）。
学習データをそろえても、OCR テキストは Linux と完全には一致しない（Windows 版 tesseract のビルドの違い。
[動作確認](windows-native.md) の「実機での結果」の 4）。

改行はリポジトリの `.gitattributes` で LF に固定してある。Git for Windows の既定（`core.autocrlf=true`）でも
作業ツリーは LF になる。

## 6. 準備ができているかを確かめる

ここまでの手順が済んでいるかを phantom-launcher で確かめられる。読むだけで、設定は何も変えない
（DST_DIR に書き込めるかだけは、一時ファイルを作ってすぐ消して確かめる）。Elasticsearch と nginx を起動してから、リポジトリ直下で:

```powershell
uv run phantom-launcher check --nginx-dir D:\nginx
```

項目ごとに `OK` / `WARN` / `NG` / `??`（確かめられない）を出し、`NG` と `WARN` には直し方を添える。
`NG` が1つでもあると終了コードは 1。確かめるのは次のとおり（`--skip ports,es` のようにグループごとに飛ばせる）。

| グループ | 確かめること |
| --- | --- |
| `tools` | uv、`.venv` の Python 3.14、`uv sync --all-packages` が済んでいるか、Node.js が LTS か |
| `build` | fox・joker のビルド（fox が `FOX_BASE_PATH=/fox` 付きか）、fox の型定義 |
| `config` | `phantom-launcher.toml` のサービスが6つか、`.env` の必須項目、`SRC_DIR` などが見えるか、`DST_DIR` がローカルで書き込めるか、各 URL が `127.0.0.1` か |
| `ocr` | `TESSERACT_CMD` の tesseract が 5.x で jpn を使えるか、`TESSDATA_PREFIX` の学習データが Linux と同じか（sha256） |
| `es` | `ES_URL` に認証なしで繋がるか、9.x か、analysis-icu・analysis-kuromoji |
| `nginx` | `<nginx>\conf\nginx.conf` が `nginx.windows.conf` と同じか（コメント・空白・`listen` のポートは無視） |
| `windows` | 長いパスが有効か、Defender の除外に `DST_DIR` が入っているか |
| `ports` | 8001・8002・8005・8007・4321・4322 をほかのプログラムが使っていないか、9200 が ES、nginx のポートが nginx か |

- `--nginx-dir` を省くと、動いている `nginx.exe` から場所を探す（見つからなければ `??`）
- Defender の除外は管理者でないと読めないので、普通の PowerShell では `??` になる。確かめるなら管理者の PowerShell で実行する
- launcher が動いている間は、サービスのポートが使われているのは正常として `OK` にする

## 7. 起動・停止

Elasticsearch と nginx を先に起動しておく。リポジトリ直下で:

```powershell
uv run phantom-launcher up --console     # このコンソールで動かす（Ctrl+C で全部止まる）
uv run phantom-launcher status           # 別のコンソールから
uv run phantom-launcher down
```

起動するプロセスは 6 個（queen・mona・skull・navi・fox・joker）。落ちたサービスは launcher が起動し直す。
ログは `var\log\launcher\<サービス>-YYYYMMDD.log`（14 日で消える）。設定は [phantom-launcher の README](https://github.com/hyperion13th144m/phantom/blob/main/scripts/launcher/README.md)。

`http://localhost:8080/` で検索画面、`http://localhost:8080/navi/` で取り込みの管理画面が開けば動いている。

## 8. ログオン時に自動で起動する

タスクスケジューラに phantom-launcher のタスクを作る。

- 全般: 「ユーザーがログオンしているときのみ実行する」（「最上位の特権で実行する」は不要）
- トリガー: ログオン時（自分のアカウント）
- 操作: プログラム `<リポジトリ>\.venv\Scripts\phantom-launcherw.exe`、引数 `up`、開始 `<リポジトリ>`。
  開始は引用符を付けずに書く。空だと `phantom-launcher.toml` と `.env` が見つからない
- 設定: 「タスクを停止するまでの時間」をオフにする（既定の 3 日のままだと launcher ごと止められる）

`phantom-launcherw.exe` は Python の gui-scripts なのでコンソール画面は出ない。止めるときは
`uv run phantom-launcher down`。

setup.ps1 で入れた Elasticsearch と nginx は launcher が起動するので、このタスクだけでよい。
手で入れた場合は、Elasticsearch と nginx はこのタスクでは起動しないので、同じ「ログオン時」のトリガーで別のタスクにする
（プログラム `<ES>\bin\elasticsearch.bat`、および `<nginx>\nginx.exe`・開始 `<nginx>`）。
Elasticsearch のタスクはコンソール画面が出る。navi は ES が起動するまで取り込みの最初に待つ（上の 3）ので、起動の順番はそろえなくてよい。

## 9. 公開されるパス

ブラウザから使うのは nginx の 8080 だけ。ルーティングは Docker と同じで、
[infra/nginx/nginx.windows.conf](https://github.com/hyperion13th144m/phantom/blob/main/infra/nginx/nginx.windows.conf) に定義されている
（パスの一覧は [docker-production.md](docker-production.md) の「5. 公開されるパス」）。

| パス | 内容 |
| --- | --- |
| `/` | 検索（joker） |
| `/fox/` | 文書ビューア |
| `/skull/` | メタ情報管理 |
| `/navi/` | 取り込みの管理 |

phantom 自体は認証を持たない。ほかの機械から見せる場合も、社内ネットワークの中にとどめること。

## 10. 最初の取り込み

`http://localhost:8080/navi/` を開いて「取り込み開始」を押すと、文書ごとに展開 → 変換 → 書誌 → 画像 → 登録が流れ、
終わった文書から検索に出る。初回は queen が起動したときにモデルを Hugging Face からダウンロードするので、
数分かかることがある（`%USERPROFILE%\.cache\huggingface` に残るので次回以降は速い。queen の health
（`http://127.0.0.1:8001/health`）の `models` が `loaded` になってから始めるとよい）。

全件（約 190 件）の取り込みは、i5-9400F で約 8 分（497 秒）だった。処理済みのものを流し直すと、元データの走査だけで 1 分弱。

定期的に取り込むなら、タスクスケジューラから navi の API を叩く:

```powershell
curl.exe -X POST http://127.0.0.1:8005/api/runs
```

操作の詳細は [運用方法](operations.md) を参照。

## 更新

setup.ps1 を使っている場合:

```powershell
uv run phantom-launcher down
git pull
powershell -ExecutionPolicy Bypass -File scripts\windows\setup.ps1
uv run phantom-launcher up --console     # またはタスクスケジューラのタスクを実行する
```

手で入れた場合:

```powershell
uv run phantom-launcher down
git pull
uv sync --all-packages
uv run phantom-fox-types
cd services\fox;   npm ci; $env:FOX_BASE_PATH='/fox'; npm run build; Remove-Item Env:FOX_BASE_PATH; cd ..\..
cd services\joker; npm ci; npm run build; cd ..\..
uv run phantom-launcher up --console     # またはタスクスケジューラのタスクを実行する
```

更新のあとに `uv run phantom-launcher check` を流すと、ビルドや設定ファイルの反映漏れがわかる。

`.env.windows.sample`・`phantom-launcher.sample.toml`・`nginx.windows.conf` が変わったときは、手元のファイルにも反映する。

文書ストアと Elasticsearch のデータは残るので、再取り込みは不要。取り込みの各段は既存の出力があればスキップするため、
更新のあとに取り込みを流し直しても差分だけが処理される。

### 取り込みが複数のサービスに分かれていたころから更新する場合

2026-10 に、取り込みの各段を受け持っていた crow・queen・noir・violet・panther・cendrillon を navi に統合し、
モデルサーバーの lavenza を queen に改名した（ポート 8001）。文書ストアと Elasticsearch のデータはそのまま使える。

- `phantom-launcher.toml` をひな形からコピーし直す
- `.env` の `LAVENZA_URL` / `LAVENZA_HOST` を `QUEEN_URL=http://127.0.0.1:8001` / `QUEEN_HOST=127.0.0.1` に置き換える
  （消えたサービスの項目は残っていても害は無い）
- `nginx.windows.conf` をコピーし直す
- `PHANTOM_HOME` の下の `crow`・`noir`・`violet`・`panther`・`cendrillon`・`queen` のフォルダ（古いタスク状態）は使わなくなるので、消してよい

## ログ

| もの | 場所 |
| --- | --- |
| phantom の各サービス | `<リポジトリ>\var\log\launcher\<サービス>-YYYYMMDD.log` |
| launcher 自身 | 同じ場所の `launcher-YYYYMMDD.log` |
| Elasticsearch | `<ES>\logs` |
| nginx | `<nginx>\logs` |

`.env` の `LOG_LEVEL`（既定 `INFO`）を `DEBUG` にすると Python サービスの出力が詳しくなる。

## データの置き場所とバックアップ

| 場所 | 内容 | バックアップ |
| --- | --- | --- |
| `DST_DIR` | 文書ストア（展開済み文書・画像・JSON） | 必要。失うと再取り込みになる |
| `PHANTOM_HOME\skull`（既定 `%LOCALAPPDATA%\phantom\skull`） | メタ情報 DB（`skull.db`、SQLite）とタスク状態 | **必須。ここだけは再生成できない**。コピーするときは launcher を止めてから |
| `<ES>\data` | Elasticsearch のインデックス | 任意（取り込みの登録の段を流し直せば再生成できる） |
| `PHANTOM_HOME\navi` | 取り込みの実行の履歴 | 不要 |
| `%USERPROFILE%\.cache\huggingface` | モデルの重み | 不要（再ダウンロードされる） |

skull の DB は `SKULL_DB_URL` に `postgresql+psycopg://user:pass@host/dbname` を指定すれば PostgreSQL に切り替えられる。

モデルを変える場合は [docker-production.md](docker-production.md) の「モデルを変更する場合」と同じ（環境変数は `.env` に書く）。

## 既知の制限

- OCR テキストは Linux と少し違う（Windows 版 tesseract のビルドの違い。学習データをそろえても残る）
- Docker の `mem_limit` に相当する保護は無い（上の「メモリの見積もり」）
- launcher をコンソール無し（`phantom-launcherw`）で動かしているときは、子プロセスに停止の合図を送れないので、
  `down` は各サービスを `taskkill /T /F` で止める。取り込みの途中で止めた場合も、もう一度始めれば続きから処理される
- `npm start`（fox・joker）は POSIX シェルの書き方なので Windows では動かない。launcher は `node dist/server/entry.mjs` を直接起動する
- Windows では huggingface_hub がシンボリックリンクを使えず、モデルのキャッシュがファイルの複製になる（警告が出るだけで動作には影響しない）
