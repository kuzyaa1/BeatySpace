# Названия таблиц BeautySpace

Рабочая база: `BeautySpace_Course`, сервер `.\SQLEXPRESS`, вход Windows.
Названия таблиц оформлены по образцу прошлогоднего BidBoom: PascalCase без подчёркиваний.

## Предметные таблицы — 15

Roles, Users, Clients, Masters, ServiceCategories, Services, MasterServices,
Schedules, Appointments, AppointmentServices, AppointmentStatusHistory,
Invoices, Payments, Expenses, AuditLogs.

## Служебные таблицы — 4

admin.Settings, admin.RolePermissions, admin.Backups, admin.ArchivedAppointments.

Имена столбцов, API и назначение ролей сохранены. При переименовании таблиц данные,
ключи и связи сохраняются; процедуры, представления и триггеры обновляются вместе с кодом.
Идентификаторы назначения шифрования оставлены прежними, чтобы открывались ранее защищённые данные.

SQL Server по-прежнему использует схемы. В запросах к предметным таблицам префикс `dbo.`
опущен; в обозревателе SSMS схема может отображаться перед именем таблицы.

Единый SQL-файл: `db/BeautySpace_All.sql`.
Обновление его после правок исходных разделов: `./db/Build-AllSql.ps1`.
Перенос старых имён: `./Update-TableNames.ps1 -Database BeautySpace_Course`.
`Initialize-Database.ps1` распознаёт старые имена и запускает этот перенос автоматически.
Он выполняет переименование и обновление зависимостей в одной транзакции.

Перед текущим переносом создана полная резервная копия SQL Server:
`BeautySpace_Course_before_names_20261127.bak` в штатной папке Backup экземпляра.
Исходная база `BeautySpace` не изменяется.
## Соответствие старых и новых имён

| Раньше | Сейчас |
|---|---|
| `roles` | `Roles` |
| `users` | `Users` |
| `clients` | `Clients` |
| `masters` | `Masters` |
| `service_categories` | `ServiceCategories` |
| `services` | `Services` |
| `master_services` | `MasterServices` |
| `schedules` | `Schedules` |
| `appointments` | `Appointments` |
| `appointment_services` | `AppointmentServices` |
| `invoices` | `Invoices` |
| `payments` | `Payments` |
| `expenses` | `Expenses` |
| `audit_logs` | `AuditLogs` |
| `appointment_status_history` | `AppointmentStatusHistory` |
| `admin.settings` | `admin.Settings` |
| `admin.role_permissions` | `admin.RolePermissions` |
| `admin.backups` | `admin.Backups` |
| `admin.archived_appointments` | `admin.ArchivedAppointments` |