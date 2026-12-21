# 本番環境のセットアップ（Windows + Docker Desktop）

Windows に Docker Desktop を入れ、[phantom-release](https://github.com/hyperion13th144m/phantom-release) を置いて
`scripts\windows\phantom-docker.cmd` を実行するだけで、
nginx・Elasticsearch を含む phantom 一式を動かす。phantom 専用の WSL ディストリビューションは作らない
（Docker Desktop は WSL2 をバックエンドに使うが、その中身は Docker Desktop が管理する）。

compose の構成そのもの（サービス・公開パス・ログ・バックアップの考え方）は
[本番環境のセットアップ（Linux + Docker）](docker-production.md) と同じ。ここでは Windows + Docker Desktop で違うところだけを書く。
Docker を使わずに動かす場合は [本番環境のセットアップ（Windows ネイティブ）](windows-production.md) を参照。

**2026-10-21 時点で、この手順は Windows 実機ではまだ流していない**（`phantom-docker.cmd config` で compose の重ね合わせだけ確かめた）。

## 前提

| | 目安 |
| --- | --- |
| OS | Windows 10 / 11（64 bit）。WSL2 が使えること |
| Docker Desktop | 4.37 以降（`docker desktop start` を使う） |
| メモリ | **16 GB 推奨**。下の「メモリ」を参照 |
| ディスク | 文書ストア + ES インデックス + モデルキャッシュ数 GB。すべて Docker Desktop の VM のディスクに入る |

### Docker Desktop のライセンス

Docker Desktop を無料で使えるのは、個人・教育・非商用のオープンソースと、
**従業員 250 人未満かつ年間売上 1,000 万米ドル未満**の組織に限られる。
これを超える組織（大規模な特許事務所・企業の知財部門など）では、Docker の有料サブスクリプションが必要になる。
導入先がどちらに当たるかは、導入前に確かめること。条件は Docker の利用規約で変わることがあるので、
最新の内容は Docker の公式サイトで確認する。

## 1. Docker Desktop を入れる

winget で入れる。

```powershell
winget install -e --id Docker.DockerDesktop
```

インストールのあと一度サインアウト（または再起動）し、Docker Desktop を一度手で起動して、初回の案内を済ませる。
続けて Docker Desktop の Settings で次を確かめる。

| 設定 | 値 | 理由 |
| --- | --- | --- |
| General → Start Docker Desktop when you sign in | オン | ログオンしたら Docker Desktop が上がり、`restart: unless-stopped` でコンテナも上がる |
| General → Use the WSL 2 based engine | オン | |

**Docker Desktop はサービスではなく、ユーザーのログオンで起動するアプリ**なので、誰もログオンしていない間は phantom も動かない。
常時動かす PC では Windows の自動ログオンを設定する。

## 2. メモリ（.wslconfig）

Docker Desktop の VM が使えるメモリは、既定で**搭載メモリの半分**。phantom はピークで約 7.5 GB 使い、
各コンテナの上限（`*_MEM_LIMIT`）の合計は約 14 GB ある（見積もりは [docker-production.md の「メモリの見積もり」](docker-production.md#メモリの見積もり)）。
16 GB の PC では既定の 8 GB だと足りなくなることがあるので、`%UserProfile%\.wslconfig` を手で作って VM のメモリを増やす。

```ini
[wsl2]
memory=12GB
```

保存したら Docker Desktop を終了し、`wsl --shutdown` してから Docker Desktop を起動し直す。
VM のメモリを増やせないときは、`.env.docker` の `ES_JAVA_OPTS=-Xms1g -Xmx1g` / `ES_MEM_LIMIT=2g` で ES を小さくする
（queen は 4.5 GB を切ると CLIP を読めないので削れない）。

## 3. ファイルを置く

本家の phantom リポジトリではなく、運用に必要なファイルだけを入れた
[phantom-release](https://github.com/hyperion13th144m/phantom-release) を使う。
`docker-compose.yml` のイメージはダイジェストで固定してあるので、同じタグからはいつでも同じ構成になる。
clone しても、GitHub Releases の ZIP を展開してもよい。

```powershell
winget install Git.Git            # clone する場合（入っていなければ）
git clone https://github.com/hyperion13th144m/phantom-release.git C:\phantom
cd C:\phantom
git checkout v1.2.0               # 使うリリースのタグ（無ければ main の最新）
```

改行は `.gitattributes` で LF に固定してあるので、Git for Windows の設定によらず Linux と同じファイルになる
（バッチファイルだけは CRLF）。ZIP を展開したフォルダ名が `phantom-release-1.2.0` などでも、compose のプロジェクト名は
`docker-compose.docker-desktop.yml` で `phantom` に固定してあるので、ボリューム名は変わらない。

イメージは `ghcr.io/hyperion13th144m/phantom-<service>` から取得する（公開パッケージなのでログインは要らない）。

## 4. `.env.docker` を作る

```powershell
cd C:\phantom
copy .env.docker.sample .env.docker
notepad .env.docker
```

[docker-production.md の「3. `.env.docker` を作る」](docker-production.md#3-envdocker-を作る) と同じ項目を書く。Docker Desktop で違うのは次の2つ。

| 変数 | Docker Desktop での扱い |
| --- | --- |
| `PHANTOM_DATA_DIR` | **使わない**。文書ストアは名前付きボリューム `phantom_phantom-data` に置く（下の「文書ストア」を参照）。`phantom-docker.cmd` が値を差し替えるので、何が書いてあってもよい |
| `PHANTOM_SRC_DIR` / `PHANTOM_HTML_SRC_DIR` | 電子データがローカルのディスクにあるなら `D:\jpodata\src` のように Windows のパスで書く（read-only で bind mount する）。**ネットワークドライブ・UNC は書けない**ので、下の「5. 電子データが SMB 共有にある場合」にする |

`PHANTOM_PUBLIC_URL` は、LAN のほかの PC から開く URL（`http://<この PC の IP アドレスか名前>:8080`）にする。

### 文書ストア

文書ストアは Windows のフォルダを bind mount せず、Docker Desktop の VM の中の名前付きボリュームに置く。
Windows のフォルダは VM の境界を越えるので、navi が大量のファイルを書くと遅くなるため。
名前付きボリュームは最初 root の持ち物なので、起動のたびに `data-init` が uid=1000 の持ち物にしてから navi が上がる。

文書ストアをエクスプローラーから直接見ることはできない（`\\wsl$\docker-desktop-data` の下にあるが、触らないこと）。
中身を取り出すときは下の「バックアップ」のようにコンテナ経由でコピーする。

## 5. 電子データが SMB 共有にある場合

Docker Desktop では、ネットワークドライブ（`Z:`）や UNC（`\\fileserver\share`）を bind mount できない。
割り当てたドライブはログオンしたユーザーのセッションにしか無く、Docker Desktop の VM からは見えないため。
そこで、共有を VM の中から CIFS で直接マウントする（`docker-compose.cifs.yml`）。

```powershell
copy .env.cifs.sample .env.cifs
notepad .env.cifs
```

`.env.cifs` があれば、`phantom-docker.cmd` が `docker-compose.cifs.yml` を自動で重ねる。書く項目は `.env.cifs.sample` のコメントを参照。

- `SMB_HOST` は IP アドレスか FQDN で書く。名前の解決は VM の中でされるので、NetBIOS 名は引けないことがある
- 資格情報は読み取り専用のアカウントにする。パスワードに `,` は使えない（マウントのオプションがカンマ区切りのため）
- マウントの設定はボリュームを作ったときに固定される。`.env.cifs` を変えたら、止めてからボリュームを消して作り直す

```powershell
scripts\windows\phantom-docker.cmd down
docker volume rm phantom_src-dir phantom_html-src-dir
scripts\windows\phantom-docker.cmd up
```

## 6. 起動・停止

```powershell
scripts\windows\phantom-docker.cmd up       # 起動（エクスプローラーからダブルクリックしてもよい）
scripts\windows\phantom-docker.cmd ps       # 状態
scripts\windows\phantom-docker.cmd logs navi
scripts\windows\phantom-docker.cmd down     # 停止（ボリュームは残る）
scripts\windows\phantom-docker.cmd update   # イメージを取り直して起動し直す
scripts\windows\phantom-docker.cmd config   # 重ねた結果の compose を表示する
```

`phantom-docker.cmd` は `docker-compose.yml` に `docker-compose.docker-desktop.yml`（と、あれば `docker-compose.cifs.yml`）を重ね、
`--env-file .env.docker`（と `.env.cifs`）を付けて `docker compose` を呼ぶ。Docker Desktop が動いていなければ起動して、
使えるようになるまで（最大 3 分）待つ。**`docker compose` を直接打つと override が重ならないので、必ずこれを使う。**

phantom-release のイメージはダイジェストで固定してあるので、`update` だけでは新しい版にならない。
新しいリリースに上げるときは、先にファイルを入れ替えてから `update` する
（clone した場合は `git fetch --tags` と `git checkout <新しいタグ>`、ZIP の場合は新しい ZIP を展開して `.env.docker`・`.env.cifs` を移す）。
文書ストアや ES のデータはボリュームに残るので、入れ替えても消えない。

一度 `up` すれば、あとは PC を再起動しても、ログオンで Docker Desktop が上がるのにあわせてコンテナも上がる（`restart: unless-stopped`）。

初回はイメージの取得と queen のモデルのダウンロードで時間がかかる。最初の取り込みは
[docker-production.md の「6. 最初の取り込み」](docker-production.md#6-最初の取り込み) と同じ。

## 7. LAN のほかの PC から開く

nginx のポート（`PHANTOM_HTTP_PORT`、既定 8080）は、Docker Desktop が Windows 側の全アドレス（0.0.0.0）で待ち受ける。
**`192.168.x.x:8080` のように IP アドレスを指定して bind しない**（Docker Desktop では不安定なことがある）。絞りたいときはファイアウォールで絞る。

LAN から開けないときは、たいてい Windows Defender ファイアウォールで止まっている。管理者の PowerShell で受信を許可する。

```powershell
New-NetFirewallRule -DisplayName "phantom (8080)" -Direction Inbound -Protocol TCP -LocalPort 8080 -Action Allow -Profile Private,Domain
```

あわせて、その PC のネットワークが「パブリック」ではなく「プライベート」（またはドメイン）になっているかを確かめる。
初めて起動したときに出るファイアウォールの許可ダイアログを閉じてしまった場合も、同じルールを足せば通る。

phantom 自体は認証を持たないので、インターネットには出さないこと。

## 8. 気をつけること

- **Elasticsearch の `vm.max_map_count`**: Linux では `sysctl` で 262144 にする（[docker-production.md](docker-production.md#前提)）。
  Docker Desktop の VM は最初から足りる値になっているはずだが、ES が起動しない・`max virtual memory areas` のログが出るときはここを疑う
- **Windows Update などでの再起動**: ログオンするまで phantom は止まっている。自動ログオンにしておくか、再起動のあとにログオンする
- **ディスク**: ボリュームはすべて Docker Desktop の VM のディスク（`%LocalAppData%\Docker\wsl` の下）に入る。C ドライブが小さいときは、
  Docker Desktop の Settings → Resources → Advanced → Disk image location で別のドライブに移す
- **ウイルス対策**: Defender のリアルタイムスキャンが VM のディスクイメージを見に行くと遅くなる。遅いときは上のディスクイメージの場所を除外する

## バックアップ

ボリュームの一覧と、何をバックアップすべきかは [docker-production.md の「ボリュームとバックアップ」](docker-production.md#ボリュームとバックアップ) と同じ
（ただし文書ストアは `phantom_phantom-data` ボリューム、ほかのボリュームも `phantom_` が前に付く）。
**`phantom_skull-data` だけは再生成できないので必ず取る。**

```powershell
# 例: skull の DB と文書ストアを C:\backup にコピーする
docker run --rm -v phantom_skull-data:/data -v C:\backup:/backup alpine tar czf /backup/skull-data.tar.gz -C /data .
docker run --rm -v phantom_phantom-data:/data -v C:\backup:/backup alpine tar czf /backup/phantom-data.tar.gz -C /data .
```
