# WhiteGate for Gershwin

[日本語](#日本語) · [English](#english)

## 日本語

[Gershwin](https://github.com/gershwin-desktop)（NextBSD）のための、ネットワークの見える化ツール一式です。

- **WhiteGate.app**：どのプログラムが、どこと通信したか。いまの通信。外からの接続を待っているプログラムと、それに外から接続できる相手（pf）。
- **Olaireky.app**：プログラムごと、通信先ごとに、どれだけ送受信したか（1 時間〜1 か月）。
- **メニューバーの WhiteGate**：記録しているかどうかと、いま通信しているプログラムの数。どちらのアプリもここから開けます。
- **whitegated**：記録を取るサービス（launchd が root で起動します）。
- **whitegatectl**：コマンドラインから（SSH でログインしているときなど）。

外からの接続は、選んだプログラムだけを受け付けられます。外へ出ていく通信は、カーネルに divert ソケットがあれば、アプリごとに許可・拒否できます（動作モード：オフ／記録だけ／保護／厳格）。

### 動作モードと、外へ出ていく通信の許可

カーネルに divert ソケット（`options IPDIVERT`、[nextbsd-kernel#475](https://github.com/nextbsd/nextbsd-kernel/issues/475)）があれば、Linux 版の WhiteGate と同じように、外へ接続しようとするプログラムをアプリごとに許可・拒否できます。ウインドウの右上の「動作モード」で切り替えます。

![WhiteGate のウインドウ：動作モードとアプリごとの許可](docs/outbound/window.png)

| モード | どうなるか |
|---|---|
| **オフ** | 何もしません（記録もしません） |
| **記録だけ** | 何も止めずに記録だけします。「保護を始める…」で、記録をもとに許可を作って保護に移ります |
| **保護（確認する）** | 許可したものは通し、まだ決めていないアプリはたずねます |
| **厳格** | 許可したもの以外は、たずねずに止めます |

アプリごとの「通信の許可」は、アプリのタブで選べます：未設定（使うときに確認）／インターネットと LAN／LAN 内だけ／通信しない（ブロック）。OS のプログラム（uid 1000 未満のもの、サービス）は、選ばなければ許可されます。

まだ決めていないアプリが通信しようとすると、確認の画面が出ます。

![確認の画面](docs/outbound/question.png)

- **許可する**／**拒否する**：答えはアプリごとに記録されます。
- **今回だけ**：そのアプリが終わるまで通します。何も記録しません。
- **これは何？ AI に聞く…**：何の通信か分からないときに。
- 30 秒たっても答えないと、そのアプリが終わるまで自動的に拒否します。うっかり Enter キーを押しても通らないよう、初めは「拒否する」が選ばれています。

![記録をもとに保護を始める](docs/outbound/start-protecting.png)

Dock の WhiteGate の盾は、いまのモードの色になります（緑：保護、赤：厳格、黄：記録だけ、灰色：オフ）。

![Dock のアイコンの色](docs/outbound/dock-icons.png)

保護か厳格を選ぶと、WhiteGate はログイン時に開くようになります（表示 ▸ ログイン時に開く。`~/Library/LoginWindow/SessionApps` に足します）。ログイン時はウインドウを出さず、Dock のアイコンだけで待ち、たずねるときに確認の画面を出します。WhiteGate が動いていないとき（ログイン前など）は、まだ決めていないアプリは拒否されます。

```sh
sudo whitegatectl mode protect                        # off、log、protect、strict
sudo whitegatectl mode protect --from-record          # 記録をもとに保護を始める
sudo whitegatectl outbound /usr/bin/fetch allow       # インターネットと LAN
sudo whitegatectl outbound /usr/bin/fetch lan         # LAN 内だけ
sudo whitegatectl outbound /usr/bin/fetch deny        # 通信しない
sudo whitegatectl outbound /usr/bin/fetch ask         # 未設定に戻す
whitegatectl outbound                                 # 決めたことと最近の判断
```

- アプリが動かす補助プログラム（Software.app がアプリを入れるときの git-remote-http など）は、そのアプリのこととしてたずねます。
- 拒否した TCP 接続はすぐ「接続を拒否されました」になり、UDP は ICMP の到達不能で知らされます。
- 判断するのは各接続の最初のパケットだけです。そのあとは pf の状態として流れ、whitegated は通りません。

カーネルに divert ソケットがないとき（いまの NextBSD の配布版のカーネル）は、「対応カーネルではないため、記録だけのモードで動いています」と表示し、保護と厳格は選べません。選んであったモードは覚えておき、対応カーネルで起動すれば戻ります。

![対応カーネルではないとき](docs/outbound/unsupported-kernel.png)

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

**パッケージで**：`sh package.sh` で whitegate-VERSION-nextbsd-desktop.pkg（NextBSD Desktop で作ったとき）か whitegate-VERSION-gershwin.pkg（Gershwin で作ったとき）ができます。`sudo pkg add` で入れると、最初の 1 回は外からの受け付けの管理（pf）が有効になります。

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

Connections coming in can be limited to the programs you choose. Connections going out can be allowed or refused per app, with divert sockets in the kernel (the modes: off, log only, protect, strict).

### Modes, and which programs may connect out

With a kernel that has divert sockets (`options IPDIVERT`, [nextbsd-kernel#475](https://github.com/nextbsd/nextbsd-kernel/issues/475)), WhiteGate allows or refuses connections going out, per app, as WhiteGate on Linux does. The mode is at the top right of the window.

![WhiteGate's window: the modes, and what each app may do](docs/outbound/window.png)

| Mode | What happens |
|---|---|
| **Off** | Nothing (nothing recorded either) |
| **Log only** | Connections are recorded, none stopped. Start protecting... allows what the record shows, and protects from then on |
| **Protect (ask first)** | What is allowed connects; an app not chosen yet is asked about |
| **Strict** | Only what is allowed connects; nothing is asked |

In the Apps tab each app may be set to: Not set yet (asks first), The Internet and the local network, The local network only, or Nothing (blocked). The system's programs (uid below 1000, services) are allowed unless chosen otherwise.

When an app not chosen yet tries to connect, WhiteGate asks:

![The question](docs/outbound/question.png)

- **Allow** / **Refuse**: kept for the app.
- **Only this time**: allowed until the app quits; nothing kept.
- **What is this? Ask an AI...**: when you don't know what it is.
- Not answered in 30 seconds, the app is refused until it quits. Refuse is the default button, so Return lets nothing through.

![Starting to protect from the record](docs/outbound/start-protecting.png)

WhiteGate's shield in the Dock takes the colour of the mode (green: protect, red: strict, amber: log only, grey: off).

![The Dock icon in each mode](docs/outbound/dock-icons.png)

Choosing Protect or Strict makes WhiteGate open at login (View > Open at Login, which adds it to `~/Library/LoginWindow/SessionApps`). Opened at login it shows no window, only its Dock icon, until it has something to ask. While WhiteGate is not running (before login, say), an app not chosen yet is refused.

```sh
sudo whitegatectl mode protect                        # off, log, protect or strict
sudo whitegatectl mode protect --from-record          # start protecting from the record
sudo whitegatectl outbound /usr/bin/fetch allow       # the Internet and the local network
sudo whitegatectl outbound /usr/bin/fetch lan         # the local network only
sudo whitegatectl outbound /usr/bin/fetch deny        # nothing
sudo whitegatectl outbound /usr/bin/fetch ask         # not set again
whitegatectl outbound                                 # the choices, and what was decided last
```

- A helper an app starts (git-remote-http, when Software.app installs an app) is asked about as that app.
- A refused TCP connection fails at once with "Connection refused"; a refused UDP one is told by an ICMP unreachable.
- Only the first packet of each connection is decided. The rest go through pf as its state, not through whitegated.

Without divert sockets in the kernel (NextBSD's released kernel today), WhiteGate says "This kernel isn't supported (no divert sockets), so WhiteGate runs in Log only", and Protect and Strict cannot be chosen. The mode chosen before is kept for when a kernel that has them starts.

![On a kernel without divert sockets](docs/outbound/unsupported-kernel.png)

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

**As a package**: `sh package.sh` makes whitegate-VERSION-nextbsd-desktop.pkg (built on NextBSD Desktop) or whitegate-VERSION-gershwin.pkg (built on Gershwin). The first `sudo pkg add` of it turns on the management of who may connect from outside (pf).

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
