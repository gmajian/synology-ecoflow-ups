#!/bin/sh
# River DSM 0.1.0-rc1. See README before running as root.
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/usr/local/sbin
export PATH LC_ALL=C SYSTEMD_PAGER=cat
unset LD_PRELOAD LD_LIBRARY_PATH LD_AUDIT DOCKER_HOST DOCKER_CONTEXT
umask 077
die() { echo "STOP: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "Run as root on the NAS"

home=/usr/local/river-nut
units=/etc/systemd/system
primary=river-primary.service
standby=river-standby.service
action=${1:-help}
valid() {
    printf '%s\n' "$1" | awk -F. 'NF!=4{exit 1}
      {for(i=1;i<=4;i++)if($i!~/^[0-9]+$/ || $i>255 || $i~/^0[0-9]/)exit 1
       if(!($1==10 || ($1==172 && $2>=16 && $2<=31) || ($1==192 && $2==168)))exit 1}
       END{if(NR!=1)exit 1}'
}
show() { systemctl show "$1" -p "$2" | sed -n "s/^$2=//p"; }
idle() { [ "$(show "$1" ActiveState)" = inactive ]; }
safe() {
    idle shutdown.target && idle safe-shutdown.target && idle "$standby" &&
    [ ! -e /tmp/ups.safedown ] && [ ! -e /tmp/ups.onbatt ] || die 'Inspect UPS/shutdown state'
}
case "$action" in
 plan|install) [ "$#" = 2 ] || die 'Supply the fixed local LAN IPv4 address'
    ipaddr=$2 ;;
 status|diagnose)
    for u in "$primary" "$standby"; do
      echo "$u"; systemctl show "$u" -p UnitFileState -p ActiveState -p SubState -p MainPID
    done
    systemctl show safe-shutdown.target -p Wants
    if [ "$action" = diagnose ]; then
      netstat -lntp | grep ':3493 ' || :
      grep '^AT ONBATT' /etc/ups/upssched.conf || :
      journalctl -u "$primary" -n 15 --no-pager || :
    fi
    ipaddr=$(cat "$home/address" 2>/dev/null || /bin/get_key_value /usr/syno/etc/ups/synoups.conf upsslave_server)
    valid "$ipaddr" || die 'Check address'
    timeout 4 /usr/bin/upsc "ups@$ipaddr" ups.status
    timeout 4 /usr/bin/upsc -c "ups@$ipaddr"
    exit ;;
 start|arm|persist|disarm|uninstall)
    [ -f "$home/river-rc1" ] && [ ! -L "$home" ] && [ "$(stat -c %u:%a "$home")" = 0:700 ] || die 'Not an rc1 install'
    ipaddr=$(cat "$home/address") ;;
 *) die 'plan IP | install IP | start --on-ac | status | diagnose | arm | persist | disarm | uninstall --on-ac' ;;
esac
valid "$ipaddr" || die 'Use a private IPv4 address'
exec 9>/run/river-rc1.lock
flock -n 9 || die 'Another operation in progress'
online() {
    r=$(timeout 4 /usr/bin/upsc "ups@$ipaddr") || return 1
    printf '%s\n' "$r" | awk -v sn="$(cat "$home/bundle/rootfs/check/expected")" '
      $1=="device.serial:" && $2==sn{ok=1}
      $1=="device.model:" && $2=="EF-UPS-RIVER" && $3==3 && $4=="Plus"{model=1}
      $1=="ups.status:" && $2=="OL" && $0!~/(OB|LB|FSD|ALARM)/{ol=1}
      END{exit !(ok && model && ol)}'
}
if [ "$action" != plan ] && [ "$action" != install ]; then
    safe
    for u in "$primary" "$standby"; do
        [ "$(show "$u" FragmentPath)" = "$units/$u" ] && [ -z "$(show "$u" DropInPaths)" ] &&
        [ "$(sha256sum <"$units/$u")" = "$(sha256sum <"$home/$u")" ] || die "Review $u"
    done
    case "$action" in
      start)
        [ "$*" = 'start --on-ac' ] && idle "$primary" || die 'Require idle primary and --on-ac'
        ports=$(netstat -lnt) || die "Cannot inspect ports"
        if ps -aux | grep -E "[u]sbhid-ups|[u]psd( |$)" | grep -v grep >/dev/null; then die "Check existing driver or server"; fi
        if echo "$ports" | grep -q ':3493 '; then die 'Port in use'; fi
        systemctl start "$primary"
        i=0
        until online 2>/dev/null; do
          i=$((i+1))
          if [ "$i" -ge 15 ]; then systemctl stop "$primary"; die 'Check USB and journal'; fi
          sleep 1
        done
        systemctl enable "$primary"
        echo 'Primary enabled. Configure DSM clients and verify logins.' ;;
      arm|persist)
        online && [ "$(show "$primary" ActiveState)" = active ] || die 'Check AC and primary'
        timeout 4 /usr/bin/upsc -c "ups@$ipaddr" | grep -Fxq "$ipaddr" || die 'Missing local DSM login'
        if [ "$action" = arm ]; then
          [ "$(show "$standby" UnitFileState)" = disabled ] || die 'Already armed?'
          systemctl --runtime enable "$standby"
        else
          systemctl enable "$standby"
          [ -L "$units/safe-shutdown.target.wants/$standby" ] || die 'Check permanent link'
        fi
        systemctl show safe-shutdown.target -p Wants | grep -F river-standby.service
        idle "$standby" || die 'Unexpected standby activity' ;;
      disarm) systemctl --runtime disable "$standby"; systemctl disable "$standby" ;;
      uninstall)
        [ "$*" = 'uninstall --on-ac' ] || die 'Move clients first and confirm --on-ac'
        [ "$(/bin/get_key_value /usr/syno/etc/ups/synoups.conf upsslave_server || :)" != "$ipaddr" ] ||
          [ "$(/bin/get_key_value /usr/syno/etc/ups/synoups.conf upsslave_enabled)" = no ] || die 'Move DSM client first'
        systemctl --runtime disable "$standby"
        systemctl disable "$standby" "$primary"
        systemctl stop "$primary"
        idle "$primary" && idle "$standby" || die 'Check services'
        for p in "$home" /run/river-nut; do
          [ ! -L "$p" ] && awk -v p="$p" '$5==p || index($5,p"/")==1{bad=1} END{exit bad}' /proc/self/mountinfo || die 'Check mounts'
        done
        rm "$units/$primary" "$units/$standby"
        systemctl daemon-reload
        rm -rf -- /run/river-nut "$home" ;;
    esac
    exit
fi
ip route get "$ipaddr" | awk -v ip="$ipaddr" '$1=="local" && $2==ip && $3=="dev" && $4=="lo"{ok=1} END{exit !ok}' || die 'Address must belong to NAS'
[ "$(show safe-shutdown.target LoadState)" = loaded ] && [ "$(show safe-shutdown.service LoadState)" = loaded ] || die 'Missing DSM safe shutdown'
grep -q 'ups-net.sh start' /usr/syno/lib/systemd/scripts/syno-safe-shutdown.sh || die 'Review DSM safe mode'
grep -q 'monuser secret slave' /usr/syno/bin/synoupscommon || die 'Unexpected DSM client defaults'
credentials() { printf '[monuser]\n  password = secret\n  upsmon secondary\n'; }
[ "$(uname -m)" = x86_64 ] || die 'Expected x86_64'
for tool in flock systemctl systemd-analyze docker runc mktemp readlink awk stat nohup timeout grep; do
    command -v "$tool" >/dev/null || die "$tool missing"
done
awk '$2=="/run" && $3=="tmpfs" && $4 !~ /(^|,)noexec(,|$)/ {ok=1} END{exit !ok}' /proc/mounts ||
    die '/run is not executable tmpfs'
awk '$1=="MemAvailable:" && $2>=262144 {ok=1} END{exit !ok}' /proc/meminfo ||
    die 'Need at least 256 MiB MemAvailable'
df -Pk /run | awk 'NR==2 && $4>=131072 {ok=1} END{exit !ok}' ||
    die 'Need 128 MiB free in /run'
src=$(readlink -f "$(command -v runc)")
printf 'Installed runc: %s\n' "$src"
tag=$(docker image inspect -f '{{.Id}}' instantlinux/nut-upsd:2.8.5-r1)
img=$tag
[ "$img" = sha256:d5d42c214fb0b2cfabc87eca5bff63f4d3632ab36ef16931ed9e03a337c6f99d ] ||
    die 'Image differs from the one checked in stage 1. Review before proceeding.' 
size=$(docker image inspect -f '{{.Size}}' "$img")
[ "$size" -le 83886080 ] || die 'Unexpected image size'
printf 'Image: %s (%s bytes)\n' "$img" "$size"
base=''
for p in /sys/bus/usb/devices/*; do
    [ -r "$p/idVendor" ] && [ -r "$p/idProduct" ] || continue
    [ "$(cat "$p/idVendor")" = 3746 ] && [ "$(cat "$p/idProduct")" = ffff ] || continue
    [ -z "$base" ] || die 'Multiple matching devices'
    base=$p
done
[ -n "$base" ] || die 'No matching USB device'
serial=$(cat "$base/serial") || die 'No USB serial'
case "$serial" in ''|*[!a-zA-Z0-9]*) die 'Unexpected USB serial format' ;; esac
usbinfo() {
    awk -F= '$1=="DEVNAME" && $2~/^bus\/usb\/[0-9]+\/[0-9]+$/ {p=$2}
             $1=="MAJOR"{m=$2} $1=="MINOR"{n=$2}
             END{if(p==""||m!="189"||n!~/^(0|[1-9][0-9]*)$/)exit 1;printf "/dev/%s %s %x:%x",p,n,m,n}' "$base/uevent"
}
info=$(usbinfo) || die 'Unexpected USB metadata'
node=${info%% *}
minor=$(echo "$info" | awk '{print $2}')
dev=${info##* }
same_device() {
    [ -c "$node" ] && [ "$(usbinfo)" = "$info" ] && [ "$(cat "$base/serial")" = "$serial" ] &&
    [ "$(stat -Lc '%t:%T' "$node")" = "$dev" ] && [ "$(stat -Lc '%d:%i' "$node")" = "$inode" ]
}
inode=$(stat -Lc '%d:%i' "$node")
same_device || die 'USB changed'
for path in "$home" /run/river-nut "$units/river-primary.service" "$units/river-standby.service"; do
    [ ! -e "$path" ] && [ ! -L "$path" ] || die "Already present: $path"
done
for unit in river-primary.service river-standby.service; do
    load=$(systemctl show -p LoadState "$unit" 2>/dev/null || :)
    case "$load" in
        LoadState=not-found) : ;;
        '') available=$(systemctl list-unit-files --no-pager) || die 'Cannot list units'
            if printf '%s\n' "$available" | awk -v u="$unit" '$1==u{hit=1} END{exit !hit}'; then die "Existing unit $unit"; fi ;;
        *) die "Review existing unit $unit" ;;
    esac
done
for path in /usr/local "$units"; do
    [ "$(readlink -f "$path")" = "$path" ] && df -Pk "$path" | awk 'NR==2 && $1=="/dev/md0" && $4>262144 {ok=1} END{exit !ok}' || die 'Check system partition'
done
d=$(mktemp -d /run/river-plan.XXXXXXXX)
cid=''
cleanup() {
    rc=$?
    trap - EXIT
    cd /
    if [ -n "$cid" ]; then docker rm -v "$cid" >/dev/null || rc=1; fi
    case "$d" in /run/river-plan.????????)
      if [ ! -d "$d/bundle/state/river-lab" ] && [ ! -d "$d/bundle/state/river-probe" ] &&
        awk -v p="$d" '$5==p || index($5,p"/")==1 {bad=1} END{exit bad}' /proc/self/mountinfo; then
          rm -rf -- "$d"
      else echo "Inspect temporary state $d" >&2; rc=1; fi ;;
    esac
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
mkdir "$d/bundle"
cd "$d/bundle"
mkdir state
cp "$src" ./runc
chmod 700 ./runc
./runc --version
# Never start this staging container. Its filesystem has no live DSM UPS configuration.
cid=$(docker create --pull=never --network none --entrypoint /bin/true "$img")
[ -n "$cid" ] || die 'Missing temporary container ID'
mkdir rootfs
chmod 755 rootfs
(umask 022; mkdir -p rootfs/lib rootfs/usr/lib rootfs/check rootfs/dev rootfs/proc rootfs/etc/nut rootfs/bin rootfs/run rootfs/var rootfs/tmp)
docker cp "$cid:/lib/." rootfs/lib/
docker cp "$cid:/usr/lib/." rootfs/usr/lib/
docker cp -L "$cid:/usr/sbin/upsd" rootfs/check/river-server
docker cp -L "$cid:/usr/bin/upsc" rootfs/check/upsc
docker cp -L "$cid:/bin/busybox" rootfs/bin/busybox
docker rm -v "$cid" >/dev/null
cid=''
[ -x rootfs/usr/lib/nut/usbhid-ups ] || die 'Driver missing'
ln -s /run rootfs/var/run
ln -s busybox rootfs/bin/sh
# Only synthetic accounts and settings. Nothing copied from production /etc.
echo 'root:x:0:0:root:/:/bin/sh' >rootfs/etc/passwd
echo 'nut:x:2039:2039:River:/run:/bin/sh' >>rootfs/etc/passwd
printf 'root:x:0:\nnut:x:2039:\n' >rootfs/etc/group
echo '127.0.0.1 localhost' >rootfs/etc/hosts
chmod 644 rootfs/etc/passwd rootfs/etc/group rootfs/etc/hosts
mkdir rootfs/sys
chmod 755 rootfs/sys

[ -x rootfs/usr/lib/nut/dummy-ups ] || die 'No simulated driver'
printf '%s\n' "$serial" >rootfs/check/expected
chmod 444 rootfs/check/expected
credentials >rootfs/etc/nut/upsd.users || die 'Unsupported DSM monitor settings'
cat >rootfs/check/init.sh <<'END_FILE'
#!/bin/sh
set -eu
umask 077
bb=/bin/busybox
fail() { echo "NUT stopped: $*" >&2; exit 1; }
[ "$$" = 1 ] && [ "$("$bb" id -u)" = 2039 ] || fail 'unexpected init context'
host=$("$bb" cat /check/host.netns)
here=$("$bb" readlink /proc/self/ns/net)
case "$1" in
 lab|probe)
    [ -n "$here" ] && [ "$host" != "$here" ] || fail 'missing network isolation'
    addr=127.0.0.1:13493 ;;
 normal|standby)
    [ "$here" = "$host" ] || fail 'host network unavailable'
    addr=@LAN@:3493 ;;
 *) exit 2 ;;
esac
if [ "$1" = lab ]; then
    [ ! -e /dev/bus/usb ] || fail 'unexpected USB mapping'
    driver=dummy-ups
else
    driver=usbhid-ups
    node=$("$bb" cat /check/node)
    [ -c "$node" ] && [ -r "$node" ] && [ -w "$node" ] || fail 'USB access'
    [ "$("$bb" stat -c '%t:%T' "$node")" = "$("$bb" cat /check/rdev)" ] || fail 'USB number'
    if [ "$1" = probe ]; then
        /usr/lib/nut/usbhid-ups -V
        /check/river-server -V
        echo 'PROBE PASS: UID 2039, USB node metadata only.'
        exit 0
    fi
    expected=$("$bb" cat /check/expected)
fi
"$bb" mkdir -m 700 /run/nut
srv=''
drv=''
finish() {
    trap - EXIT HUP INT TERM
    [ -z "$srv" ] || kill -TERM "$srv" 2>/dev/null || :
    [ -z "$drv" ] || kill -TERM "$drv" 2>/dev/null || :
    "$bb" sleep 1
}
trap finish EXIT
trap 'exit 1' HUP INT
trap 'echo "River init: TERM received, requesting exit 0" >&2; exit 0' TERM
/usr/lib/nut/"$driver" -aups -F -u nut >/dev/null 2>&1 &
drv=$!
i=0
while [ ! -S "/run/nut/$driver-ups" ]; do
    kill -0 "$drv" && [ "$i" -lt 7 ] || fail 'driver not ready'
    "$bb" sleep 1
    i=$((i+1))
done
# Use a dedicated name for the server to avoid collisions with DSM's own upsd.
/check/river-server -F -u nut &
srv=$!
bad=0
while :; do
    "$bb" sleep 2
    kill -0 "$drv" && kill -0 "$srv" || fail 'child exited'
    report=$("$bb" timeout -k 1 3 /check/upsc "ups@$addr" 2>/dev/null) || report=''
    field() { printf '%s\n' "$report" | "$bb" awk -v k="$1:" '$1==k{sub(/^[^:]*:[ \t]*/,"");print;exit}'; }
    st=$(field ups.status)
    case " $st " in
      *" OL "*|*" OB "*|*" LB "*|*" FSD "*)
        if [ "$1" = lab ]; then
            [ "$st" = OL ] && [ "$(field battery.charge)" = 81 ] || fail 'dummy data mismatch'
            echo "LAB PASS: isolated dummy-ups -> river-server -> upsc, UID 2039, OL 81%."
            exit 0
        fi
        [ "$(field device.serial)" = "$expected" ] && [ "$(field driver.name)" = usbhid-ups ] || fail 'unexpected identity'
        bad=0 ;;
      *) bad=$((bad+1)); [ "$bad" -lt 5 ] || fail 'no fresh UPS readings' ;;
    esac
done
END_FILE
cat >run.sh <<'END_FILE'
#!/bin/sh
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH LC_ALL=C
umask 077
die() { echo "STOP: $*" >&2; exit 1; }
cd "$(dirname "$0")"
dir=$(pwd -P)
action=$1
case "$action" in
 lab|probe) case "$dir" in /run/river-plan.????????/bundle) ;; *) exit 2;; esac ;;
 normal|standby) [ "$dir" = /run/river-nut ] || exit 2 ;;
 *) exit 2 ;;
esac
rm -f rootfs/check/host.netns rootfs/check/node rootfs/check/rdev
readlink /proc/self/ns/net >rootfs/check/host.netns
chmod 444 rootfs/check/host.netns
net='{"type":"network"},'
rule=''
mapping=''
sys=''
if [ "$action" = lab ]; then
    cat >rootfs/etc/nut/ups.conf <<'CONF'
[ups]
  driver = dummy-ups
  port = /etc/nut/river.seq
  mode = dummy-loop
CONF
    printf 'ups.model: RiverLab\nbattery.charge: 81\nups.status: OL\nTIMER 60\n' >rootfs/etc/nut/river.seq
    printf 'LISTEN 127.0.0.1 13493\nSTATEPATH /run/nut\n' >rootfs/etc/nut/upsd.conf
else
base=''
for p in /sys/bus/usb/devices/*; do
    [ -r "$p/idVendor" ] && [ -r "$p/idProduct" ] || continue
    [ "$(cat "$p/idVendor")" = 3746 ] && [ "$(cat "$p/idProduct")" = ffff ] || continue
    [ -z "$base" ] || die 'Multiple matching devices'
    base=$p
done
[ -n "$base" ] || die 'No matching USB device'
serial=$(cat "$base/serial") || die 'No USB serial'
case "$serial" in ''|*[!a-zA-Z0-9]*) die 'Unexpected USB serial format' ;; esac
usbinfo() {
    awk -F= '$1=="DEVNAME" && $2~/^bus\/usb\/[0-9]+\/[0-9]+$/ {p=$2}
             $1=="MAJOR"{m=$2} $1=="MINOR"{n=$2}
             END{if(p==""||m!="189"||n!~/^(0|[1-9][0-9]*)$/)exit 1;printf "/dev/%s %s %x:%x",p,n,m,n}' "$base/uevent"
}
info=$(usbinfo) || die 'Unexpected USB metadata'
node=${info%% *}
minor=$(echo "$info" | awk '{print $2}')
dev=${info##* }
same_device() {
    [ -c "$node" ] && [ "$(usbinfo)" = "$info" ] && [ "$(cat "$base/serial")" = "$serial" ] &&
    [ "$(stat -Lc '%t:%T' "$node")" = "$dev" ] && [ "$(stat -Lc '%d:%i' "$node")" = "$inode" ]
}
inode=$(stat -Lc '%d:%i' "$node")
same_device || die 'USB changed'

    [ "$serial" = "$(cat rootfs/check/expected)" ] || die 'UPS identity changed'
    printf '%s\n' "$node" >rootfs/check/node
    printf '%s\n' "$dev" >rootfs/check/rdev
    chmod 444 rootfs/check/node rootfs/check/rdev
    rm -f rootfs/etc/nut/river.seq
    cat >rootfs/etc/nut/ups.conf <<CONF
[ups]
  driver = usbhid-ups
  port = auto
  vendorid = 3746
  productid = ffff
  serial = "$serial"
CONF
    printf 'LISTEN @LAN@ 3493\nSTATEPATH /run/nut\n' >rootfs/etc/nut/upsd.conf
    sys='{"destination":"/sys","type":"sysfs","source":"sysfs","options":["nosuid","noexec","nodev","ro"]},'
    mapping='{"destination":"'"$node"'","type":"bind","source":"'"$node"'","options":["bind","rw","nosuid","noexec"]},'
    rule=',{"allow":true,"type":"c","major":189,"minor":'"$minor"',"access":"rw"}'
    if [ "$action" != probe ]; then net=''; fi
fi
chown 0:2039 rootfs/etc/nut/*
chmod 640 rootfs/etc/nut/*
cat >config.json <<JSON
{
  "ociVersion":"1.0.2",
  "process":{
    "terminal":false,"user":{"uid":2039,"gid":2039},
    "args":["/bin/sh","/check/init.sh","$action"],"cwd":"/",
    "env":["PATH=/bin:/check:/usr/lib/nut","LANG=C","NUT_CONFPATH=/etc/nut","NUT_STATEPATH=/run/nut","NUT_PIDPATH=/run/nut","NUT_ALTPIDPATH=/run/nut","NUT_QUIET_INIT_SSL=true"],
    "capabilities":{"bounding":[],"effective":[],"inheritable":[],"permitted":[],"ambient":[]},
    "noNewPrivileges":true
  },
  "root":{"path":"rootfs","readonly":true},
  "mounts":[
    {"destination":"/proc","type":"proc","source":"proc","options":["nosuid","noexec","nodev","ro"]},
    {"destination":"/dev","type":"tmpfs","source":"tmpfs","options":["nosuid","noexec","mode=755","size=1048576"]},
    $sys
    $mapping
    {"destination":"/run","type":"tmpfs","source":"tmpfs","options":["nosuid","nodev","noexec","mode=700","uid=2039","gid=2039","size=4194304"]},
    {"destination":"/tmp","type":"tmpfs","source":"tmpfs","options":["nosuid","nodev","noexec","mode=1777","size=1048576"]}
  ],
  "linux":{
    "namespaces":[{"type":"pid"},$net{"type":"ipc"},{"type":"uts"},{"type":"mount"}],
    "devices":[],
    "resources":{"devices":[{"allow":false,"access":"rwm"}$rule]}
  }
}
JSON

umask 022
exec ./runc --root "$dir/state" run "river-$action" </dev/null
END_FILE
cat >ready.sh <<'END_FILE'
#!/bin/sh
# A bounded readiness window. An unavailable UPS must not stall shutdown.
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
i=0
while [ "$i" -lt 7 ]; do
    st=$(timeout -k 1 1 /usr/bin/upsc ups@@LAN@ ups.status 2>/dev/null) || st=''
    case " $st " in *" OL "*|*" OB "*|*" LB "*) exit 0 ;; esac
    sleep 1
    i=$((i+1))
done
exit 1
END_FILE
cat >"$d/start.sh" <<'END_FILE'
#!/bin/sh
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
umask 077
cd /
d=/run/river-nut
awk '$2=="/run" && $3=="tmpfs" && $4 !~ /(^|,)noexec(,|$)/ {ok=1} END{exit !ok}' /proc/mounts
if [ ! -e "$d" ]; then
    tmp=$(mktemp -d /run/river-copy.XXXXXXXX)
    cp -a /usr/local/river-nut/bundle/. "$tmp/"
    chmod 700 "$tmp"
    mv -T "$tmp" "$d"
fi
[ ! -L "$d" ] && [ "$(stat -c %u:%a "$d")" = 0:700 ]
exec /bin/sh "$d/run.sh" normal
END_FILE
sed -i "s/@LAN@/$ipaddr/g" rootfs/check/init.sh run.sh ready.sh
chmod 444 rootfs/check/init.sh
for f in rootfs/check/init.sh run.sh ready.sh "$d/start.sh"; do /bin/sh -n "$f"; done
# Construct just the relevant dependency graph. No DSM executable is copied
# or invoked by the model. Only DSM units are placeholders. The two River units are actual unit files.
for unit in shutdown.target final.target basic.target sysinit.target; do
    printf '[Unit]\nDescription=Model %s\nDefaultDependencies=no\n' "$unit" >"$d/$unit"
done
cat >"$d/river-primary.service" <<'UNIT'
[Unit]
Description=River NUT normal service
After=network.target
Before=ups-net.service
[Service]
Type=simple
ExecStart=/bin/sh /usr/local/river-nut/start.sh
Restart=always
RestartSec=5s
TimeoutStopSec=10s
[Install]
WantedBy=multi-user.target
UNIT
cat >"$d/river-standby.service" <<'UNIT'
[Unit]
Description=River NUT safe mode service
DefaultDependencies=no
After=shutdown.target final.target river-primary.service
Before=safe-shutdown.service
[Service]
Type=simple
ExecStart=/bin/sh /run/river-nut/run.sh standby
ExecStartPost=-/bin/sh /run/river-nut/ready.sh
TimeoutStartSec=20s
Restart=always
RestartSec=5s
TimeoutStopSec=8s
StandardOutput=null
StandardError=null
[Install]
WantedBy=safe-shutdown.target
UNIT
cat >"$d/ups-net.service" <<'UNIT'
[Unit]
Description=Model DSM network UPS client
[Service]
ExecStart=/bin/sh -c "exit 0"
UNIT
cat >"$d/safe-shutdown.service" <<'UNIT'
[Unit]
Description=Model DSM safe shutdown
DefaultDependencies=no
Requires=shutdown.target final.target
After=shutdown.target final.target
[Service]
ExecStart=/bin/sh -c "exit 0"
UNIT
cat >"$d/safe-shutdown.target" <<'UNIT'
[Unit]
Description=Model DSM standby request
DefaultDependencies=no
Wants=shutdown.target final.target safe-shutdown.service river-standby.service
After=shutdown.target final.target safe-shutdown.service
UNIT
cat >"$d/multi-user.target" <<'UNIT'
[Unit]
Description=Model startup
Wants=river-primary.service ups-net.service
UNIT
run_verify() {
    SYSTEMD_UNIT_PATH="$d" SYSTEMD_GENERATOR_PATH=/dev/null SYSTEMD_LOG_COLOR=0 \
        timeout 15 systemd-analyze verify "$@" >"$d/result" 2>&1 || {
        head -n 12 "$d/result"; die 'static model failed'; return 0; }
    if [ -s "$d/result" ]; then
        head -n 12 "$d/result"
        die 'Inspect systemd diagnostics'
    else
        echo 'Static model: no reported errors'
    fi
}
echo 'Startup model'
run_verify "$d/multi-user.target" "$d/river-primary.service"
echo 'Standby model'
run_verify "$d/safe-shutdown.target" "$d/river-standby.service"

echo 'Testing server in private network without USB...'
timeout -k 3 23 /bin/sh ./run.sh lab || die 'Lab failure'
same_device || die 'USB changed'
timeout -k 3 12 /bin/sh ./run.sh probe || die 'USB metadata probe failure'
# A production bundle never needs the simulation executable.
rm -f rootfs/usr/lib/nut/dummy-ups config.json rootfs/check/host.netns rootfs/check/node rootfs/check/rdev
[ ! -e rootfs/etc/nut/river.seq ] && grep -q 'driver = usbhid-ups' rootfs/etc/nut/ups.conf || die 'Production config not restored'
[ -z "$(ls -A state)" ] || die 'Residual OCI state'

same_device || die 'USB changed'
echo 'PLAN PASS. Simulation and USB metadata only.'
[ "$action" = install ] || exit 0
cd "$d"
printf '%s\n' "$ipaddr" >address
touch river-rc1
mkdir -m 700 "$home"
cp -a address river-rc1 bundle start.sh river-primary.service river-standby.service "$home/"
for unit in river-primary.service river-standby.service; do
    [ ! -e "$units/$unit" ] && [ ! -L "$units/$unit" ] || die 'Unit appeared during installation'
    cp "$unit" "$units/$unit"
    chmod 644 "$units/$unit"
done
systemctl daemon-reload

for u in "$primary" "$standby"; do
    idle "$u" && [ "$(show "$u" UnitFileState)" = disabled ] || die "Inspect $u"
done
echo 'Staged disabled units. Review USB and port ownership before start.'
