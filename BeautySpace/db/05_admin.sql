SET XACT_ABORT ON;
BEGIN TRANSACTION;

IF SCHEMA_ID(N'admin') IS NULL
    EXEC(N'CREATE SCHEMA admin AUTHORIZATION dbo');

IF COL_LENGTH(N'Users', N'email') < 3000
    ALTER TABLE Users ALTER COLUMN email nvarchar(1500) NOT NULL;
IF COL_LENGTH(N'Clients', N'phone') < 1024
    ALTER TABLE Clients ALTER COLUMN phone nvarchar(512) NOT NULL;
IF COL_LENGTH(N'Masters', N'phone') < 1024
    ALTER TABLE Masters ALTER COLUMN phone nvarchar(512) NOT NULL;
IF COL_LENGTH(N'Clients', N'first_name') < 1536
BEGIN
    ALTER TABLE Clients ALTER COLUMN first_name nvarchar(768) NOT NULL;
    ALTER TABLE Clients ALTER COLUMN last_name nvarchar(768) NOT NULL;
    ALTER TABLE Clients ALTER COLUMN middle_name nvarchar(768) NULL;
END;
IF COL_LENGTH(N'Masters', N'first_name') < 1536
BEGIN
    ALTER TABLE Masters ALTER COLUMN first_name nvarchar(768) NOT NULL;
    ALTER TABLE Masters ALTER COLUMN last_name nvarchar(768) NOT NULL;
    ALTER TABLE Masters ALTER COLUMN middle_name nvarchar(768) NULL;
END;
IF COL_LENGTH(N'Users', N'session_version') IS NULL
    ALTER TABLE Users ADD session_version int NOT NULL CONSTRAINT DF_users_session_version DEFAULT (0);

IF OBJECT_ID(N'admin.Settings', N'U') IS NULL
BEGIN
    CREATE TABLE admin.Settings (
        setting_id int PRIMARY KEY CHECK (setting_id = 1),
        backup_enabled bit NOT NULL,
        backup_hour int NOT NULL CHECK (backup_hour BETWEEN 0 AND 23),
        retention_days int NOT NULL CHECK (retention_days BETWEEN 1 AND 365),
        archive_enabled bit NOT NULL,
        archive_after_days int NOT NULL CHECK (archive_after_days BETWEEN 1 AND 3650),
        encryption_algorithm varchar(20) NOT NULL CHECK (encryption_algorithm IN ('AES-128-GCM','AES-256-GCM'))
    );
    INSERT INTO admin.Settings VALUES (1, 0, 2, 30, 0, 365, 'AES-256-GCM');
END;

IF OBJECT_ID(N'admin.RolePermissions', N'U') IS NULL
BEGIN
    CREATE TABLE admin.RolePermissions (
        role_id int NOT NULL REFERENCES Roles(role_id),
        permission_code varchar(30) NOT NULL,
        enabled bit NOT NULL,
        PRIMARY KEY (role_id, permission_code)
    );
END;

INSERT INTO admin.RolePermissions (role_id, permission_code, enabled)
SELECT r.role_id, p.permission_code, p.enabled
FROM Roles r JOIN (VALUES
    ('CLIENT','BOOKING_READ',1), ('CLIENT','BOOKING_CREATE',1), ('CLIENT','BOOKING_STATUS',1),
    ('CLIENT','INVOICE_READ',1), ('CLIENT','ARCHIVE_READ',0),
    ('MASTER','BOOKING_READ',1), ('MASTER','BOOKING_STATUS',1), ('MASTER','ARCHIVE_READ',0),
    ('MANAGER','BOOKING_READ',1), ('MANAGER','BOOKING_CREATE',1), ('MANAGER','BOOKING_STATUS',1),
    ('MANAGER','CATALOG_WRITE',1), ('MANAGER','INVOICE_READ',1), ('MANAGER','INVOICE_WRITE',1),
    ('MANAGER','PAYMENT_WRITE',1), ('MANAGER','EXPENSE_WRITE',1), ('MANAGER','ARCHIVE_READ',1),
    ('DIRECTOR','FINANCE_READ',1)
) p(role_code, permission_code, enabled) ON p.role_code = r.role_code
WHERE NOT EXISTS (
    SELECT 1 FROM admin.RolePermissions rp WHERE rp.role_id = r.role_id AND rp.permission_code = p.permission_code
);

IF OBJECT_ID(N'admin.Backups', N'U') IS NULL
BEGIN
    CREATE TABLE admin.Backups (
        backup_id uniqueidentifier PRIMARY KEY,
        file_name nvarchar(180) NOT NULL UNIQUE,
        created_at datetimeoffset(7) NOT NULL DEFAULT SYSUTCDATETIME(),
        size_bytes bigint NOT NULL,
        is_automatic bit NOT NULL,
        verified_at datetimeoffset(7) NOT NULL,
        recovery_database nvarchar(128) NULL,
        recovered_at datetimeoffset(7) NULL,
        deleted_at datetimeoffset(7) NULL
    );
END;

IF EXISTS (SELECT 1 FROM sys.columns
           WHERE object_id=OBJECT_ID(N'admin.Backups') AND name=N'recovery_database' AND is_nullable=0)
    ALTER TABLE admin.Backups ALTER COLUMN recovery_database nvarchar(128) NULL;

IF OBJECT_ID(N'admin.ArchivedAppointments', N'U') IS NULL
BEGIN
    CREATE TABLE admin.ArchivedAppointments (
        appointment_id int PRIMARY KEY REFERENCES Appointments(appointment_id),
        archived_at datetimeoffset(7) NOT NULL DEFAULT SYSUTCDATETIME(),
        reopened_at datetimeoffset(7),
        payload nvarchar(max) NOT NULL
    );
END;

IF COL_LENGTH(N'admin.ArchivedAppointments', N'reopened_at') IS NULL
    ALTER TABLE admin.ArchivedAppointments ADD reopened_at datetimeoffset(7);

COMMIT TRANSACTION;
