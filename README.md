# WhiteGate for Gershwin

[日本語](#日本語) · [English](#english)

## 日本語

[Gershwin](https://github.com/gershwin-desktop)（NextBSD）のための、ネットワークの見える化ツール一式です。

- **WhiteGate.app**：どのプログラムが、どこと通信したか。いまの通信。外からの接続を待っているプログラムと、それに外から接続できる相手（pf）。
- **Olaireky.app**：プログラムごと、通信先ごとに、どれだけ送受信したか（1 時間〜1 か月）。
- **メニューバーの WhiteGate**：記録しているかどうかと、いま通信しているプログラムの数。どちらのアプリもここから開けます。
- **whitegated**：記録を取るサービス（launchd が root で起動します）。
- **whitegatectl**：コマンドラインから（SSH でログインしているときなど）。

外へ出ていく通信は止めません（記録するだけです）。外からの接続は、選んだプログラムだけを受け付けられます。

### 入れ方

**Build から**：Build のカタログで WhiteGate を選びます。

**手で**：

```sh
. /System/Library/Makefiles/GNUstep.sh
gmake && sudo -E gmake install
```

| もの | 場所 |
|---|---|
| WhiteGate.app、Olaireky.app | /System/Applications |
| メニューバーの WhiteGate | /System/Library/MenuExtras（ログインし直すと出ます） |
| whitegated | /Local/Library/WhiteGate（/Local/Library/LaunchDaemons/org.whitegate.daemon.plist） |
| whitegatectl | /Local/bin |
| 記録 | /Local/Library/WhiteGate/State |

記録はブート環境をまたいで共有される /Local にあるので、NextBSD を更新しても残ります。`sudo -E gmake uninstall` で外せます（記録は残ります）。

入れただけでは pf は有効になりません。WhiteGate の「外からの受け付け」タブで「管理する…」を選びます。

**パッケージで**：`sh package.sh` で whitegate-VERSION-gershwin.pkg ができます。`sudo pkg add` で入れると、最初の 1 回は外からの受け付けの管理（pf）が有効になります。

### 以前の版から

WhiteGate 0.3（glib と D-Bus を使う版）と Olaireky 0.1 の記録（log.json、notes.json、inbound.json、traffic.sqlite）は、最初の起動のときにそのまま引き継ぎます。それらのパッケージが入っているときは、先に外してください。

```sh
sudo pkg delete olaireky whitegate
```

### 仕組み

- whitegated は bpf（libpcap）でパケットのヘッダーだけを見て、ソケット（sysctl の net.inet.*.pcblist と kern.file）からそのプログラムを調べます。名前は、受け取った DNS の答えから付けます。
- すぐ終わるプログラム（DNS の問い合わせ、host、fetch、スクリプトの中の curl など）は、調べに行く前にいなくなります。そのため、whitegated は DTrace（NextBSD のカーネルに含まれる）で、送ったその時のプロセスと、起動したプログラムのファイルを受け取っています。外からの接続は、それを待っていたサービス（sshd など）のものとして記録します。
- アプリとは Unix ソケット /var/run/whitegate.sock を通して話します。メッセージは、4 バイトの長さとプロパティリスト（Common/WGMessage.h）です。読むのは誰でもできます（管理者でない人には自分のプログラムの通信量だけ）。変更できるのは root か、WhiteGate 自身のウィンドウかメニューバーから操作する管理者（wheel）だけです。
- 記録はプロパティリスト（log.plist、notes.plist、inbound.plist、settings.plist）と SQLite（traffic.sqlite）です。
- 依存するのは GNUstep、libpcap（OS に含まれる）、sqlite3 だけです。

### ライセンス

MIT

## English

Network visibility tools for [Gershwin](https://github.com/gershwin-desktop) (NextBSD).

- **WhiteGate.app**: which programs connected where, what is connected now, and which programs wait for connections, with who may reach them from outside (pf).
- **Olaireky.app**: how much each program, and each other end, sent and received, from the last hour to the last month.
- **WhiteGate in the menu bar**: whether it is recording, and how many programs are connected now. Both applications open from there.
- **whitegated**: the service that keeps the record (launchd starts it as root).
- **whitegatectl**: the same from the command line (over SSH, say).

Connections going out are recorded, not stopped. Connections coming in can be limited to the programs you choose.

### Installing

**With Build**: choose WhiteGate in Build's catalog.

**By hand**:

```sh
. /System/Library/Makefiles/GNUstep.sh
gmake && sudo -E gmake install
```

| What | Where |
|---|---|
| WhiteGate.app, Olaireky.app | /System/Applications |
| WhiteGate in the menu bar | /System/Library/MenuExtras (shows after logging in again) |
| whitegated | /Local/Library/WhiteGate (/Local/Library/LaunchDaemons/org.whitegate.daemon.plist) |
| whitegatectl | /Local/bin |
| The records | /Local/Library/WhiteGate/State |

The records are in /Local, which every boot environment shares, so they stay through an update of NextBSD. `sudo -E gmake uninstall` takes it away (the records stay).

Installing does not turn on pf: choose Manage... in WhiteGate's Waiting for connections tab.

**As a package**: `sh package.sh` makes whitegate-VERSION-gershwin.pkg. The first `sudo pkg add` of it turns on the management of who may connect from outside (pf).

### From the versions before

The records of WhiteGate 0.3 (the version with glib and D-Bus) and Olaireky 0.1 (log.json, notes.json, inbound.json, traffic.sqlite) are taken over the first time whitegated starts. If their packages are installed, remove them first:

```sh
sudo pkg delete olaireky whitegate
```

### How it works

- whitegated reads only the headers of the packets (bpf, through libpcap), and finds the program from the sockets (sysctl net.inet.*.pcblist and kern.file). Names come from the DNS answers the computer receives.
- A short program (a DNS question, host, fetch, a script's curl) is gone before whitegated looks, so whitegated also hears from DTrace (part of NextBSD's kernel) which process sent, at that moment, and which file each program started from. A connection from outside is recorded as the service's that waited for it (sshd and so on).
- The applications talk to it over the Unix socket /var/run/whitegate.sock. A message is 4 bytes of length and a property list (Common/WGMessage.h). Anyone may read; someone who is not an administrator sees the traffic of their own programs only. Only root, or an administrator (wheel) in WhiteGate's own window or menu bar item, may change anything.
- The records are property lists (log.plist, notes.plist, inbound.plist, settings.plist) and SQLite (traffic.sqlite).
- It needs only GNUstep, libpcap (part of the system) and sqlite3.

### License

MIT
