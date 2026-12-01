#!/usr/bin/env bash
# Только отдельная учебная VM Rocky Linux 10. Не запускать на production.
set -Eeuo pipefail
export LC_ALL=C
L=/opt/webinar-lab; B=$L/bin; E=$L/evidence; M=/mnt/webinar-frozen
SL=webinarlab.slice; O=webinar-oom.service; F=webinar-fd.service; C=webinar-core.service; D=webinar-d.service; T=webinar-thaw; Z=webinar-z.service
trap 'echo "Ошибка в строке $LINENO; проверьте вывод. Для восстановления: lab.sh reset" >&2; if [[ ${1:-} == dstate ]]; then thaw; fi' ERR
usage(){ echo 'lab.sh prep | check | oom | segfault | dstate | kill-d | thaw | zstate | core | fd | reset | status'; }
[[ ${1:-} != help ]] || { usage; exit; }
[[ $EUID == 0 ]] || { echo 'Требуется root'; exit 1; }
owned_mount(){ local dev; dev=$(findmnt -n -M "$M" -o SOURCE) || return 1; [[ $dev == /dev/loop* ]] && [[ $(losetup -n -O BACK-FILE "$dev") == "$L/frozen.img" ]]; }
mount_lab(){ if findmnt -n -M "$M" >/dev/null; then owned_mount || { echo 'Чужая ФС: отказ'; return 1; }; else mount -o loop "$L/frozen.img" "$M"; fi; }
thaw(){
 local msg
 if owned_mount; then
  # EINVAL означает, что файловая система уже разморожена. Другие ошибки не скрываем.
  if ! msg=$(xfs_freeze -u "$M" 2>&1); then
   [[ $msg == *'Invalid argument'* ]] || { printf '%s\n' "$msg" >&2; return 1; }
  fi
 fi
}
# Остановка только юнитов с фиксированными учебными именами.
stop_unit(){
 local unit=$1 load
 load=$(systemctl show "$unit" -p LoadState --value 2>/dev/null || true)
 [[ -n $load && $load != not-found ]] || return 0
 systemctl stop "$unit"
 systemctl reset-failed "$unit" 2>/dev/null || true
}
# Ожидаем выгрузки старого временного юнита перед повторным запуском.
clear_unit(){
 local unit=$1 load i
 stop_unit "$unit"
 for i in {1..30}; do
  load=$(systemctl show "$unit" -p LoadState --value 2>/dev/null || true)
  [[ -z $load || $load == not-found ]] && return 0
  sleep .2
 done
 echo "Юнит $unit всё ещё загружен; проверьте status перед повтором" >&2
 return 1
}
# Проверяем результат, а не полагаемся на фиксированную задержку.
wait_failed(){
 local unit=$1 seconds=$2 state i
 for ((i=0;i<seconds*5;i++)); do
  state=$(systemctl show "$unit" -p ActiveState --value)
  [[ $state == failed ]] && return 0
  if [[ $state == inactive ]]; then break; fi
  sleep .2
 done
 systemctl status "$unit" --no-pager -l || true
 echo "Ожидаемое аварийное завершение $unit не подтверждено" >&2
 return 1
}
check(){
 cat /etc/rocky-release
 printf 'Kernel: %s\n' "$(uname -r)"
 [[ $(uname -m) == x86_64 && $(ps -p 1 -o comm=) == systemd ]]
 printf 'cgroup: %s\n' "$(stat -fc %T /sys/fs/cgroup)"
 [[ $(stat -fc %T /sys/fs/cgroup) == cgroup2fs ]]
 sysctl kernel.core_pattern
 [[ $(sysctl -n kernel.core_pattern) == *systemd-coredump* ]]
 printf 'coredumpctl: %s\n' "$(command -v coredumpctl)"
 printf 'gdb: %s\n' "$(command -v gdb)"
 command -v coredumpctl >/dev/null; command -v gdb >/dev/null; command -v strace >/dev/null
 printf 'journald: %s\n' "$(systemctl is-active systemd-journald)"
 systemctl is-active --quiet systemd-journald
 printf 'coredump socket: %s\n' "$(systemctl is-active systemd-coredump.socket)"
 systemctl is-active --quiet systemd-coredump.socket
 for n in lab.sh memhog segvnull segv7 fdleak zstate; do [[ -x $B/$n ]]; done
 [[ -s $L/frozen.img ]]
 echo 'Стенд готов (проверка предусловий, не проверка всех сценариев)'
}
prep(){
 . /etc/os-release; [[ $ID == rocky && ${VERSION_ID%%.*} == 10 && $(uname -m) == x86_64 && $(ps -p 1 -o comm=) == systemd && $(stat -fc %T /sys/fs/cgroup) == cgroup2fs ]] || { echo 'Нужна VM Rocky 10 с systemd и cgroup v2'; return 1; }
 [[ ${LAB_CONFIRM:-} == YES ]] || { echo 'Подтвердите отдельную учебную VM: LAB_CONFIRM=YES bash lab.sh prep'; return 1; }
 dnf install -y procps-ng strace gdb xfsprogs gcc glibc-devel binutils util-linux
 command -v coredumpctl >/dev/null || dnf install -y /usr/bin/coredumpctl
 install -d -m 0755 "$B" "$L/src"; install -d -m 0700 "$E"
 install -m 0755 "$(readlink -f "$0")" "$B/lab.sh.tmp"; mv "$B/lab.sh.tmp" "$B/lab.sh"
 mkdir -p /etc/systemd/journald.conf.d /etc/systemd/coredump.conf.d /var/log/journal
 printf '[Journal]\nStorage=persistent\n' > /etc/systemd/journald.conf.d/99-webinar-lab.conf
 systemctl restart systemd-journald; journalctl --flush
 printf '[Coredump]\nStorage=external\nCompress=yes\nProcessSizeMax=64M\nExternalSizeMax=64M\nMaxUse=256M\nKeepFree=512M\n' > /etc/systemd/coredump.conf.d/99-webinar-lab.conf
 # Применяем только поставляемый системой конфиг core, не все sysctl.
 if [[ $(sysctl -n kernel.core_pattern) != *systemd-coredump* ]]; then
  [[ -f /usr/lib/sysctl.d/50-coredump.conf ]] || { echo 'Нет штатного конфига coredump'; return 1; }
  sysctl -p /usr/lib/sysctl.d/50-coredump.conf
 fi
 systemctl start systemd-coredump.socket
 cat > "$L/src/memhog.c" <<'C'
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
int main(void){
 for(int i=0;i<300;i++){
  char *p=malloc(1024*1024); if(!p){perror("malloc");return 1;}
  memset(p,1,1024*1024); if(i%16==0){printf("allocated %d MiB\n",i+1);fflush(stdout);} usleep(50000);
 }
 return 0;
}
C
 cat > "$L/src/segvnull.c" <<'C'
#include <stdio.h>
int main(void){volatile int *p=(int*)0; printf("%d\n",*p);return 0;}
C
 cat > "$L/src/segv7.c" <<'C'
#include <unistd.h>
static void crash(void){const char *s="read-only literal"; volatile char *p=(volatile char *)s; (void)*p; *p='X';}
static void worker(void){crash();}
int main(void){sleep(1);worker();return 0;}
C
 cat > "$L/src/fdleak.c" <<'C'
#include <stdio.h>
#include <errno.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
int main(void){int n=0;
 while(open("/etc/hostname",O_RDONLY)>=0)n++;
 int e=errno; printf("opened %d fds: %s (errno %d)\n",n,strerror(e),e);fflush(stdout);
 sleep(900);return 0;}
C
 # Родитель намеренно откладывает waitpid, чтобы продемонстрировать зомби.
 cat > "$L/src/zstate.c" <<'C'
#include <stdio.h>
#include <unistd.h>
#include <sys/wait.h>
int main(void){
 pid_t child=fork();
 if(child<0){perror("fork");return 1;}
 if(child==0)_exit(0);
 sleep(120);
 waitpid(child,NULL,0);
 sleep(30);
 return 0;
}
C
 for n in memhog segvnull segv7 fdleak zstate; do
  gcc -Wall -Wextra -O0 -g -fno-omit-frame-pointer -no-pie "$L/src/$n.c" -o "$B/$n.tmp"
  mv -f "$B/$n.tmp" "$B/$n"
 done
 mkdir -p "$M"
 if findmnt -n -M "$M" >/dev/null; then owned_mount || { echo 'Чужая ФС'; return 1; }; thaw; fi
 if [[ ! -e $L/frozen.img ]]; then truncate -s 512M "$L/frozen.img"; if ! mkfs.xfs -q "$L/frozen.img"; then rm -f "$L/frozen.img"; return 1; fi; fi
 mount_lab
 check
}
ready(){ [[ -x $B/memhog && -x $B/lab.sh && -x $B/zstate ]] || { echo 'Сначала prep'; exit 1; }; }
mark(){ date '+%Y-%m-%d %H:%M:%S' > "$E/$1.since"; }
case ${1:-help} in
 prep) prep;;
 check) check;;
 oom) ready; clear_unit "$O"; clear_unit webinar-keeper.service; stop_unit "$SL"; mark oom
 # Живой keeper удерживает родительскую cgroup; снимки до и после — даже после удаления дочерней группы.
 systemd-run --unit=webinar-keeper --slice="$SL" -p MemoryAccounting=yes -p RuntimeMaxSec=15min /usr/bin/sleep 900
 cg=$(systemctl show "$SL" -p ControlGroup --value)
 [[ -n $cg && -r /sys/fs/cgroup$cg/memory.events ]]
 cat "/sys/fs/cgroup$cg/memory.events" > "$E/oom.before.events"
 rm -f "$E/oom.events"
 systemd-run --unit="$O" --slice="$SL" -p Type=exec -p MemoryAccounting=yes -p MemoryMax=80M -p MemorySwapMax=0 -p RuntimeMaxSec=30s -p Restart=no "$B/memhog"
 wait_failed "$O" 40
 cat "/sys/fs/cgroup$cg/memory.events" | tee "$E/oom.events"
 systemctl show "$O" -p Result -p ExecMainCode -p ExecMainStatus
 before=$(awk '$1=="oom_kill"{print $2}' "$E/oom.before.events")
 after=$(awk '$1=="oom_kill"{print $2}' "$E/oom.events")
 [[ $before =~ ^[0-9]+$ && $after =~ ^[0-9]+$ && $after -gt $before ]] || { echo 'Рост oom_kill не подтверждён; не считать OOM доказанным' >&2; exit 1; };;
 segfault) ready; mark segfault; for n in segvnull segv7; do rc=0; "$B/$n" || rc=$?; echo "$n: shell status=$rc"; [[ $rc == 139 ]] || { echo "SIGSEGV не подтверждён" >&2; exit 1; }; done;;
 dstate) ready; thaw; clear_unit "$D"; clear_unit "$T.timer"; clear_unit "$T.service"; mount_lab; rm -f "$E/dstate.pid" "$E/dstate.start"; mark dstate
 # Таймер независим от терминала, запускается до заморозки.
 systemd-run --unit="$T" --on-active=180s "$B/lab.sh" thaw
 xfs_freeze -f "$M"
 rm -f "$E/dstate.strace"
 # Трассируем с момента запуска: attach к уже заблокированной задаче может зависнуть.
 systemd-run --unit="$D" -p Type=simple -p TimeoutStopSec=5s /usr/bin/strace -tt -T -e trace=openat,write,close -o "$E/dstate.strace" /usr/bin/dd if=/dev/zero of="$M/blocked-write" bs=4096 count=1 status=none
 for i in {1..50}; do tracer=$(systemctl show "$D" -p MainPID --value); p=$(pgrep -P "$tracer" -x dd | head -1 || true); if [[ -n $p ]] && [[ $(ps -o stat= -p "$p") == D* ]]; then echo "$p" > "$E/dstate.pid"; awk '{print $22}' "/proc/$p/stat" > "$E/dstate.start"; ps -o pid,stat,wchan:32,cmd -p "$p"; exit 0; fi; sleep .2; done
 thaw; echo 'D (непрерываемое ожидание) не подтверждено; ФС разморожена'; exit 1;;
 kill-d) ready
 # Проверяем PID, время старта и принадлежность учебному юниту до отправки SIGKILL.
 p=$(cat "$E/dstate.pid"); start=$(cat "$E/dstate.start")
 cg=$(systemctl show "$D" -p ControlGroup --value)
 if [[ $p =~ ^[0-9]+$ && -n $cg && -r /proc/$p/stat ]] && [[ $(ps -o comm= -p "$p") == dd && $(awk '{print $22}' "/proc/$p/stat") == "$start" ]] && grep -Fxq "0::$cg" "/proc/$p/cgroup"; then
  kill -KILL "$p"
  echo "SIGKILL отправлен учебному dd: PID=$p"
 else
  echo 'Учебный процесс уже исчез или не соответствует сохранённым данным; сигнал не отправлен' >&2
 fi;;
 thaw) thaw;;
 zstate) ready; clear_unit "$Z"; systemd-run --unit="$Z" -p Type=exec -p RuntimeMaxSec=3min "$B/zstate"
 parent=$(systemctl show "$Z" -p MainPID --value)
 for i in {1..20}; do
  child=$(ps --ppid "$parent" -o pid=,stat= | awk '$2 ~ /^Z/{print $1; exit}')
  if [[ -n $child ]]; then ps -o pid,ppid,stat,wchan:32,comm -p "$parent,$child"; exit 0; fi
  sleep .1
 done
 echo 'Зомби не найден' >&2; exit 1;;
 core) ready; clear_unit "$C"; mark core
 systemd-run --unit="$C" -p Type=exec -p LimitCORE=infinity -p Restart=no "$B/segv7"
 wait_failed "$C" 20
 [[ $(systemctl show "$C" -p ExecMainStatus --value) == 11 ]] || { echo 'SIGSEGV не подтверждён' >&2; exit 1; }
 echo 'Служба завершилась; сохранение дампа проверяется отдельно через coredumpctl';;
 fd) ready; clear_unit "$F"; mark fd; systemd-run --unit="$F" -p Type=exec -p LimitNOFILE=64 -p RuntimeMaxSec=15min "$B/fdleak";;
 reset) ready; thaw; for u in "$D" "$T.timer" "$T.service" "$F" "$C" "$O" "$Z" webinar-lecture-live.service webinar-exit-example.service webinar-keeper.service "$SL"; do stop_unit "$u"; done; if owned_mount; then umount "$M"; fi; echo 'Сброс завершён; журналы и дампы сохранены';;
 status) systemctl list-units --all 'webinar*' --no-pager; findmnt -M "$M" || true;;
 *) usage; exit 2;;
esac
