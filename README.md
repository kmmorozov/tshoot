# Вебинар: диагностика падений процессов — Rocky Linux 10

## Комплект

- `01_Лекция.md` — самодостаточные демонстрации с созданием учебных служб и построчным разбором вывода; четыре строго заданные темы, 40 минут: методика (10), коды (10), OOM (12), состояния процессов (8).
- `02_Лабораторная.md` — пять заданий, 50 минут: OOM (10), segfault (8), зависание (10), core (14), FD (8); начало и сброс включены в время заданий.
- `lab.sh` — единая точка запуска; запись на frozen XFS запускается под strace, PID dd и трасса сохраняются в evidence.
- `03_Сигналы_и_коды_возврата.md` — отдельный справочник, вне обязательного тайминга.

## Запуск

Только отдельная VM Rocky Linux 10 Minimal x86-64, root, snapshot, 2–4 ГиБ RAM, 2 vCPU, 20 ГиБ диск. Загрузить lab.sh:

```bash
# Устанавливаем актуальную редакцию стенда и учебных программ
LAB_CONFIRM=YES bash lab.sh prep
# Проверяем предусловия
/opt/webinar-lab/bin/lab.sh check
# Сбрасываем предыдущие учебные инциденты
/opt/webinar-lab/bin/lab.sh reset
```

| Команда lab.sh | Назначение |
|---|---|
| prep | Установка и сборка |
| check | Проверка окружения |
| oom | Ограниченный OOM |
| segfault | Два аварийных обращения |
| dstate | Ожидание записи на frozen XFS |
| kill-d | SIGKILL проверенному учебному dd (PID, время старта, cgroup) |
| thaw | Досрочная разморозка |
| zstate | Создание учебного зомби для лекции; не отдельное задание лабы |
| core | Падение с дампом |
| fd | Исчерпание FD |
| reset | Останов и отмонтирование |
| status | Состояние стенда |

## Ответы ведущего / критерии приёмки

| Опыт | Обязательная улика | Вывод |
|---|---|---|
| OOM | CONSTRAINT_MEMCG и рост oom_kill | Ограничение группы, а не обязательно RAM хоста |
| Segfault | SIGSEGV/139, разные адреса доступа, исходник | Недопустимая операция с памятью |
| D (непрерываемое ожидание) | STAT=D, wchan, трасса strace до/после разморозки | Ожидание в ядре; killable-ожидания возможны |
| Core | coredumpctl показывает дамп и gdb bt показывает crash/worker/main | Найдена инструкция/строка падения |
| FD | errno 24, лимит 64, FD около 64 | Исчерпан RLIMIT_NOFILE |

## Перед вебинаром

1. Подготовить чистую VM, выполнить prep и check.
2. Сначала пройти лекцию на отдельной VM от начала до конца, включая создание и остановку `webinar-lecture-live.service`, `webinar-exit-example.service`, `webinar-oom.service`, `webinar-core.service`, `webinar-z.service` и `webinar-d.service`. После её финального reset по очереди выполнить все пять опытов строго по лабораторной. Зафиксировать фактический вывод для демонстрации на случай отсутствия записей ядра или особенностей сборки.
3. Проверить автоматическое thaw, оставив опыт D на 180 секунд; проверить отсутствие D-задачи после thaw.
4. Повторить каждый опыт после reset; проверить наличие нового OOM-снимка, свежего дампа и нового MainPID.
5. Сделать snapshot подготовленной VM для раздачи участникам. При необходимости исходную конфигурацию системы вернуть из snapshot: reset не удаляет пакеты, настройки journald/coredump, образы и журналы.

## Ограничения проверки

Синтаксис Bash, извлечение/компиляция учебных программ и локальные тесты описаны в ПРОВЕРКА.md. Запуск systemd, OOM в cgroup, strace на замороженной XFS и обработка core требуют проверки на целевой VM. В среде подготовки нет Rocky Linux 10 с PID 1 systemd и возможностью проводить mount/cgroup-тесты; end-to-end выполнение на целевой VM необходимо до вебинара. Ожидаемые результаты в лабораторной — учебные ориентиры, не протокол реального запуска на Rocky. Не отключаются SELinux, Yama или firewall. Глобальные настройки journald/coredump изменяются только на подтверждённом учебном стенде. Не запускать одновременно несколько экземпляров скрипта на одной VM.

## Согласованность учебных объектов

| Объект | Откуда берётся | Когда читаем |
|---|---|---|
| webinar-lecture-live.service | systemd-run в §1.1 лекции | §1.1–1.3, затем stop |
| webinar-exit-example.service | systemd-run в §2.2А | §2.2А, затем reset-failed |
| webinar-oom.service | lab.sh oom | §2.2Б и §3 лекции; задание 1 создаёт заново |
| webinar-core.service | lab.sh core | §2.2В; задание 4 создаёт заново |
| webinar-d.service | lab.sh dstate | §4 лекции и задание 3; PID dd сохраняется после подтверждения D (непрерываемое ожидание) |
| webinar-z.service | lab.sh zstate | §4 лекции; учебный родитель и его ребёнок Z (зомби) |
| webinar-fd.service | lab.sh fd | Задание 5; PID живого процесса |
| evidence/oom.before.events, oom.events | lab.sh oom | Сравнение до и после OOM |
| evidence/dstate.pid, dstate.start, dstate.strace | lab.sh dstate | /proc и strace; kill-d проверяет принадлежность процесса |

Комментарии после `  #` в примерах вывода — учебные пояснения, а не реальные строки терминала. В лекции порядок разделов имеет значение, но лабораторная не требует результатов лекции.

## Документация для сверки

- [systemd.exec](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html) — значения результатов службы и сигналов.
- [systemd-run](https://www.freedesktop.org/software/systemd/man/latest/systemd-run.html) — создание временных юнитов.
- [systemctl](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html) — show, status и их коды возврата.
- [Документация ядра: cgroup v2](https://docs.kernel.org/admin-guide/cgroup-v2.html) — иерархия и memory.events.
- [fsfreeze(8)](https://www.man7.org/linux/man-pages/man8/fsfreeze.8.html) — блокировка записей на замороженной ФС.
- [systemd-coredump](https://www.freedesktop.org/software/systemd/man/latest/systemd-coredump.html) — обработка и сохранение дампов.
