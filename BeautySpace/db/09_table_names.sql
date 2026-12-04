SET XACT_ABORT ON;
BEGIN TRANSACTION;
-- Metadata-only migration. Keys, relationships and all row data are preserved.
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo') AND name COLLATE Latin1_General_100_BIN2=N'roles')
BEGIN
    EXEC sys.sp_rename N'dbo.roles', N'Roles', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo') AND name COLLATE Latin1_General_100_BIN2=N'users')
BEGIN
    EXEC sys.sp_rename N'dbo.users', N'Users', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo') AND name COLLATE Latin1_General_100_BIN2=N'clients')
BEGIN
    EXEC sys.sp_rename N'dbo.clients', N'Clients', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo') AND name COLLATE Latin1_General_100_BIN2=N'masters')
BEGIN
    EXEC sys.sp_rename N'dbo.masters', N'Masters', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo') AND name COLLATE Latin1_General_100_BIN2=N'service_categories')
BEGIN
    EXEC sys.sp_rename N'dbo.service_categories', N'ServiceCategories', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo') AND name COLLATE Latin1_General_100_BIN2=N'services')
BEGIN
    EXEC sys.sp_rename N'dbo.services', N'Services', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo') AND name COLLATE Latin1_General_100_BIN2=N'master_services')
BEGIN
    EXEC sys.sp_rename N'dbo.master_services', N'MasterServices', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo') AND name COLLATE Latin1_General_100_BIN2=N'schedules')
BEGIN
    EXEC sys.sp_rename N'dbo.schedules', N'Schedules', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo') AND name COLLATE Latin1_General_100_BIN2=N'appointments')
BEGIN
    EXEC sys.sp_rename N'dbo.appointments', N'Appointments', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo') AND name COLLATE Latin1_General_100_BIN2=N'appointment_services')
BEGIN
    EXEC sys.sp_rename N'dbo.appointment_services', N'AppointmentServices', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo') AND name COLLATE Latin1_General_100_BIN2=N'invoices')
BEGIN
    EXEC sys.sp_rename N'dbo.invoices', N'Invoices', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo') AND name COLLATE Latin1_General_100_BIN2=N'payments')
BEGIN
    EXEC sys.sp_rename N'dbo.payments', N'Payments', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo') AND name COLLATE Latin1_General_100_BIN2=N'expenses')
BEGIN
    EXEC sys.sp_rename N'dbo.expenses', N'Expenses', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo') AND name COLLATE Latin1_General_100_BIN2=N'audit_logs')
BEGIN
    EXEC sys.sp_rename N'dbo.audit_logs', N'AuditLogs', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo') AND name COLLATE Latin1_General_100_BIN2=N'appointment_status_history')
BEGIN
    EXEC sys.sp_rename N'dbo.appointment_status_history', N'AppointmentStatusHistory', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'admin') AND name COLLATE Latin1_General_100_BIN2=N'settings')
BEGIN
    EXEC sys.sp_rename N'admin.settings', N'Settings', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'admin') AND name COLLATE Latin1_General_100_BIN2=N'role_permissions')
BEGIN
    EXEC sys.sp_rename N'admin.role_permissions', N'RolePermissions', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'admin') AND name COLLATE Latin1_General_100_BIN2=N'backups')
BEGIN
    EXEC sys.sp_rename N'admin.backups', N'Backups', N'OBJECT';
END;
IF EXISTS (SELECT 1 FROM sys.tables WHERE schema_id=SCHEMA_ID(N'admin') AND name COLLATE Latin1_General_100_BIN2=N'archived_appointments')
BEGIN
    EXEC sys.sp_rename N'admin.archived_appointments', N'ArchivedAppointments', N'OBJECT';
END;
COMMIT TRANSACTION;