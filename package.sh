#!/bin/sh
# Builds WhiteGate's package for NextBSD: whitegate-VERSION-FLAVOR.pkg, with
# whitegated, whitegatectl, WhiteGate.app, Olaireky.app and WhiteGate's menu
# bar item. FLAVOR is the system it is built on, and for:
#   nextbsd-desktop  NextBSD Desktop (27.1 and later): GNUstep is NextBSD's
#                    own (the NextBSD-gnustep package), sqlite3 is in base
#   gershwin         the Gershwin desktop on NextBSD: sqlite3 from a package
#
#   sh package.sh [output folder]      (on NextBSD, from the repository)
#
# NextBSD's pkg installs a package file that is not NextBSD's own only under
# /usr/local and /var, so the files are in /usr/local:
#   /usr/local/libexec/whitegate/whitegated
#   /usr/local/bin/whitegatectl
#   /usr/local/share/whitegate/WhiteGate.app, Olaireky.app,
#     WhiteGate.gsmenuextra and org.whitegate.daemon.plist
# and its scripts link the applications into /Local/Applications and the
# menu bar item into /Local/Library/MenuExtras, and copy the plist into
# /Local/Library/LaunchDaemons (launchd starts it at boot). The records stay
# in /Local/Library/WhiteGate/State, shared by every boot environment.
#
# The first installation manages who may connect from outside (pf): the
# programs waiting for connections then are reachable from the LAN only,
# and new ones from no one until chosen in WhiteGate. Removing the package
# stops whitegated, which takes its rules away and leaves pf as it was; the
# choices stay, and installing it again takes them up.
set -e
cd "$(dirname "$0")"
TOP=$(pwd)
OUT=${1:-$TOP}
VERSION=$(cat VERSION)
if pkg info -e NextBSD-gnustep; then
  FLAVOR=nextbsd-desktop
  SYSTEM="NextBSD Desktop"
else
  FLAVOR=gershwin
  SYSTEM="Gershwin (NextBSD)"
fi
# sqlite3: the package's, where it is one; NextBSD Desktop has it in base.
if pkg info -e sqlite3; then
  DEPS="  sqlite3: { origin: \"$(pkg query %o sqlite3)\", version: \"$(pkg query %v sqlite3)\" },"
else
  DEPS=
fi
LIBEXEC=/usr/local/libexec/whitegate
SHARE=/usr/local/share/whitegate
WORK=$(mktemp -d /tmp/whitegate-pkg.XXXXXX)
STAGE=$WORK/stage
trap 'rm -rf "$WORK"' EXIT

. /System/Library/Makefiles/GNUstep.sh
gmake clean >/dev/null
gmake

install -d $STAGE$LIBEXEC $STAGE/usr/local/bin $STAGE$SHARE
install -m 755 whitegated/obj/whitegated $STAGE$LIBEXEC/whitegated
install -m 755 whitegatectl/obj/whitegatectl $STAGE/usr/local/bin/whitegatectl
sed "s|@LIBEXEC@|$LIBEXEC|g" org.whitegate.daemon.plist.in > $STAGE$SHARE/org.whitegate.daemon.plist
cp -R WhiteGate/WhiteGate.app Olaireky/Olaireky.app MenuExtra/WhiteGate.gsmenuextra $STAGE$SHARE/

# What pkg needs: the files (owned by root) and where their dependencies are.
(cd $STAGE/usr/local && find . -type f -o -type l | sed 's|^\./||' | sort) > $WORK/plist
cat > $WORK/+MANIFEST <<EOF
name: whitegate
version: "$VERSION"
origin: local/whitegate
comment: "WhiteGate: what programs connect to, how much they send, and who may connect from outside"
desc: <<EOD
WhiteGate for $SYSTEM: what this computer's programs connect to
(WhiteGate), how much they send and receive (Olaireky), and who may connect
to it from outside (pf). With a kernel that has divert sockets (options
IPDIVERT), it can also ask which programs may connect out, and keep the
answer per program. Both are in /Local/Applications; WhiteGate is also in
the menu bar.
EOD
maintainer: "wainohito@users.noreply.github.com"
www: "https://github.com/wainohito/whitegate-next"
prefix: /usr/local
abi: "$(pkg config abi)"
licenselogic: "single"
licenses: [ "MIT" ]
deps: {
$DEPS
}
EOF
cat >> $WORK/+MANIFEST <<'EOF'
scripts: {
  pre-install: <<EOD
# Olaireky's own package of before: this one has Olaireky in it.
if [ -e /usr/local/share/olaireky/Olaireky.app ]; then
  echo "Remove the olaireky package first (sudo pkg delete olaireky): this package has Olaireky in it."
  exit 1
fi
EOD
  post-install: <<EOD
L=/Local
S=/usr/local/share/whitegate
P=$L/Library/LaunchDaemons/org.whitegate.daemon.plist
mkdir -p $L/Applications $L/Library/MenuExtras $L/Library/LaunchDaemons $L/Library/WhiteGate/State
chmod 700 $L/Library/WhiteGate/State
FIRST=yes
for f in inbound.plist inbound.json; do [ -e $L/Library/WhiteGate/State/$f ] && FIRST= ; done
# One built and installed with gmake (Build) before: the package takes its place.
[ -e $P ] && launchctl unload $P 2>/dev/null || true
rm -f $L/Library/WhiteGate/whitegated $L/bin/whitegatectl
# WhiteGate 0.3 asked over D-Bus; installed over it, its policy stays behind.
rm -f /usr/local/etc/dbus-1/system.d/org.whitegate.Daemon1.conf
rm -rf /System/Applications/WhiteGate.app /System/Applications/Olaireky.app \
  /System/Library/MenuExtras/WhiteGate.gsmenuextra
for f in Applications/WhiteGate.app Applications/Olaireky.app Library/MenuExtras/WhiteGate.gsmenuextra; do
  rm -rf $L/$f
  ln -s $S/$(basename $f) $L/$f
done
cp $S/org.whitegate.daemon.plist $P
chmod 644 $P
launchctl load $P || true
# The first time: manage who may connect from outside (pf).
if [ -n "$FIRST" ]; then
  i=0
  until /usr/local/bin/whitegatectl status >/dev/null 2>&1 || [ $i -ge 30 ]; do sleep 1; i=$((i+1)); done
  if /usr/local/bin/whitegatectl inbound on >/dev/null 2>&1; then
    echo "WhiteGate now manages who may connect from outside (pf)."
  else
    echo "WhiteGate could not turn on pf: choose Manage... in WhiteGate's Waiting for connections tab."
  fi
fi
EOD
  pre-deinstall: <<EOD
L=/Local
P=$L/Library/LaunchDaemons/org.whitegate.daemon.plist
# Stopping, whitegated takes its rules away, and turns pf off if it turned
# it on. The choices stay for the next time.
[ -e $P ] && launchctl unload $P 2>/dev/null || true
rm -f $P
for f in Applications/WhiteGate.app Applications/Olaireky.app Library/MenuExtras/WhiteGate.gsmenuextra; do
  [ -L $L/$f ] && rm -f $L/$f || true
done
exit 0
EOD
}
messages: [
  { message: <<EOD
WhiteGate and Olaireky are in /Local/Applications. WhiteGate's menu bar item
shows after you log in again. The records are in /Local/Library/WhiteGate/State.
WhiteGate と Olaireky は /Local/Applications にあります。メニューバーの
WhiteGate は、ログインし直すと出ます。記録は /Local/Library/WhiteGate/State に
あります。
EOD
  , type: install },
  { message: <<EOD
WhiteGate's records stay in /Local/Library/WhiteGate/State; remove the folder
if you no longer need them.
WhiteGate の記録は /Local/Library/WhiteGate/State に残っています。要らなければ
フォルダーを削除してください。
EOD
  , type: remove }
]
EOF

mkdir -p "$OUT"
# The GNUstep libraries are the system's (/System/Library/Libraries), not a
# package's: pkg is not to look for them.
pkg -o SHLIB_REQUIRE_IGNORE_GLOB='libgnustep-*,libobjc.so*,libBlocksRuntime.so*' \
  create -M $WORK/+MANIFEST -r $STAGE -p $WORK/plist -o "$OUT"
mv "$OUT/whitegate-$VERSION.pkg" "$OUT/whitegate-$VERSION-$FLAVOR.pkg"
echo "$OUT/whitegate-$VERSION-$FLAVOR.pkg"
