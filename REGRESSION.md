# Регрессия MX Control 0.8.0

Общий код проверен командой `./test.sh` на Linux x86_64 с официальным Swift 6.4.4. Скрипт также проверяет синтаксис всех исходников. На этом компьютере нет macOS SDK, поэтому сборку AppKit/IOKit и работу с физической мышью этот прогон не проверяет.

| Функция | Что действительно проверили в облаке | Что проверить на Mac |
|---|---|---|
| Основное и боковое колёса | 128 непрерывных потоков в обеих осях, ограничение 160 мс и отсутствие очереди. Нулевые дельты, отсев инерции, ID источника, множители, дробные шаги и реверс. Нет подписки на ненужный ввод; при доступе сохраняются CG и резервный ограниченный IOHID. | Крутить оба колеса 10–15 с без пауз, менять скорость и реверс; проверить трекпад и постороннюю мышь. |
| Вибрация | Выкл., основные и дополнительные волны, сохранность старых и неизвестных ID, маска доступных волн; после чтения маски план подписок обновляется. После сбоя нет нарастающей очереди. | Тест-импульсы, сила, остановка без «хвоста», вибрация при удержании и приглушение при 0%. |
| Левая/правая и боковые кнопки, карта, переназначение | 660 последовательностей кликов/отпусканий, пассивный и ошибочный ввод, подписки только на нужные события, подписи карты, сохранённый профиль. Три канала HID++ принимают только свои ответы. | Обычные клики при закрытых настройках, средняя/боковые кнопки, реальные сочетания клавиш и функция на карте. |
| DPI/курсор | 157 значений на шкале, корректный пакет записи и чтение подтверждения, ошибочные значения и ответ, настройка восстановления, раздельные дедлайны повторов. | Применить и сверить фактический DPI; проверить сон и переподключение при включённом и выключенном восстановлении. |
| Mission Control и рабочие столы | Разбор HID++ для кнопки жестов, откат временного перехвата, одиночный тап, направление, отсутствие тапа после жеста, отмена и чтение сочетаний без правки настроек. 100 отмен реального CFRunLoop с искусственным источником. | Mission Control на отпускании, по одному переходу влево/вправо между двумя столами, не переключать трекпадом. |
| Заряд, зарядка и отсутствие данных | Варианты 0x1004/0x1000/показание системы, маски и 0–100, чтение только при открытой поверхности или явном запросе, недоступность и отсев устаревших ответов. | Проценты и статус зарядки в окне и меню; открытие после долгой паузы; выключение и подключение. |
| Разрешения и подсказка | Все комбинации эффективного доступа, только отсутствующие пункты, путь и текущий шаг; задан отдельный график проверки без сканирования. | Открыть нативный раздел; проверить компактную сводку и отдельное окно, закрытие при завершении и ⌘W. Ничего не выдаётся автоматически. |
| «Окна приложения» и «Показать рабочий стол», откат | Нативные коды/модификаторы, преференции, отключённые сочетания. Декодер старых ключей по-прежнему читает старые назначения и DPI, дополнительные назначения отдельны. | Проверить App Exposé и Show Desktop, отличить Fn+F11 от клавиши громкости. |
| Скрытый значок и возврат в настройки | Сохранение выбора, создание/поднятие одного окна, закрытие не означает выход, расчёт включения зарядки UI. | Снять галочку, закрыть окно, проверить мышь; открыть работающий MXControl.app из Finder и Spotlight, через Dock и ⌘,; проверить, что нет второго окна, и вернуть значок. |
| Устройство и фон | Сценарий 10 минут: 201 обращение к реестру в прежнем расписании против 6 (штатные уведомления) / 51 (запасной режим) в новом, включая старт. Изолированная имитация всплеска из 150 уведомлений, сон, пробуждение и добавление дочерних служб. 31 дешёвая проверка доступа в штатном фоне. | Подключить/отключить, уснуть/разбудить, проверить повтор доступа и действий без открытия настроек. |

**Эти числа описывают выполненные тесты, а не проценты CPU или мегабайты памяти.** Нативный прогон начинайте с `sh Tools/check-macos.sh`: он тестирует логику и собирает ARM64 без подписи, открытия программы, установки или изменения доступа.

## Сравнение нагрузки на Mac

1. Сравните отдельно свои установленные версии в одинаковых условиях: тот же Mac, те же функции и DPI, одна мышь, нет второго ПО, управляющего ею. Дайте приложению и подключению стабилизироваться. Проверяйте версии последовательно, не держите их запущенными вместе.
2. Закройте окно и вспомогательную панель; не трогайте мышь 60 секунд. Запустите локально `sh Tools/measure-idle.sh 60`. Скрипт не запускает приложение и читает только уже запущенный MXControl. Он напечатает накопленное время CPU и RSS в начале и конце. Разность CPU time отражает работу за этот отрезок; RSS показывает резидентную память, не всю нагрузку на систему.
3. Повторите с открытым окном и при непрерывной прокрутке с теми же назначениями. Сравните одинаковые сценарии несколько раз. Для фоновых пробуждений и Energy Impact можно дополнительно использовать «Мониторинг системы» или Instruments на Mac; отсутствие окна и скрытый значок сами по себе не доказывают нулевую нагрузку.

## Shared installation

Six Linux contract tests (`python3 Tests/package_shared.py`) model the macOS
packaging tools. They verify the fixed /Applications destination, a nonrelocatable
bundle, app-only payload, signature/identity validation, and no replacement or partial
output after failure. The 22 existing cloud test groups also pass. No Swift or app
metadata changed for this packaging-only update.

On Apple Silicon, use `sh Tools/check-macos.sh` first. Build the installer using
`./build.sh --shared-pkg` in a fresh source directory. Use `pkgutil --expand` to
inspect PackageInfo (install location /Applications, no scripts); inspect payload
entries before installing. After installing, verify the signature of
/Applications/MXControl.app and compare the designated requirement to the prior
copy. With a saved rollback and no other copies active, open the exact same path
as both users. Check profile/menu settings stay separate and that the permission
assistant reports what each session is missing. Test the actual MX Master 4 in each
session and once after fast switching. There was no native package build, install or
account-switching test in Linux.

## 0.9.0: MagSpeed and wheel speed

Portable test fixtures verify modes, all configurable threshold and force bytes, invalid/unavailable controls, no write without a change, stale-state conflicts and readback after set. Only the settings panel initiates wheel reads; normal background operation does not poll MagSpeed. Unrelated scroll senders and momentum are unchanged. Test a saved 350% profile, 0% on each axis with the other axis still active, and restoring 100%. For hardware verification, set each MagSpeed mode once, spin slowly and quickly in Auto, compare two safe force levels, verify the top hardware button and readback after using it, and confirm reverse/scroll haptics still work. Do not have Options+ writing to the same hardware during the comparison.

## 0.9.1: offline MagSpeed and app defaults

Two additional groups exercise eventual application, fresh capability validation, a failed write remaining pending, repeat as a no-op, bounded retry, cancellation after reset, and isolated macOS preference domains. The foreground Quartz-session property is checked before a queued write. No periodic MagSpeed polling in the ordinary background path. Physical verification: with the MX Master 4 off, save SmartShift with a clear threshold, quit/reopen the app, connect the mouse with the app window closed, reopen and confirm the queue cleared and readback matches. Repeat after reconnect, on the second account, and with an intentionally unapproved input permission. Test reset with a non-default software profile and pending record; check existing hardware state and permissions are unchanged.

## 0.9.2: reset consistency, HID lifetime and session handoff

The UI-source check allows exactly one reset entry and its confirmation. Shared Swift tests select the native action for every configurable control and simulate 512 active-session/sleep event sequences with duplicated and interleaved notifications. A generation check on commands prevents new writes from work queued before sleep, disconnect, switch or quit. HID report buffers are allocated only after a successful open. Input fractional state is discarded when releasing the event tap. Manual refresh retries partially failed special controls.

For physical verification switch A → B → A without logging either user out, with different harmless bindings; test sustained scrolling, active mapping without duplicates, and Mission Control tap and hold + left/right. The synthetic lifecycle test does not prove Bluetooth/receiver capture handoff or vibration.
