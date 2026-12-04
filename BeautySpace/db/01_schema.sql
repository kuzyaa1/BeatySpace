SET XACT_ABORT ON;
BEGIN TRANSACTION;

CREATE TABLE Roles (
    role_id int IDENTITY(1,1) PRIMARY KEY,
    role_code varchar(20) NOT NULL UNIQUE,
    role_name nvarchar(100) NOT NULL
);

CREATE TABLE Users (
    user_id int IDENTITY(1,1) PRIMARY KEY,
    role_id int NOT NULL REFERENCES Roles,
    login nvarchar(100) NOT NULL UNIQUE CHECK (LEN(TRIM(login)) > 0),
    password_hash nvarchar(512) NOT NULL,
    email nvarchar(254) NOT NULL,
    status varchar(20) NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'DISABLED'))
);

CREATE TABLE Clients (
    client_id int IDENTITY(1,1) PRIMARY KEY,
    user_id int NOT NULL UNIQUE REFERENCES Users,
    last_name nvarchar(100) NOT NULL,
    first_name nvarchar(100) NOT NULL,
    middle_name nvarchar(100),
    phone nvarchar(30) NOT NULL,
    registration_date date NOT NULL DEFAULT CAST(SYSDATETIMEOFFSET() AT TIME ZONE 'Russian Standard Time' AS date)
);

CREATE TABLE Masters (
    master_id int IDENTITY(1,1) PRIMARY KEY,
    user_id int NOT NULL UNIQUE REFERENCES Users,
    last_name nvarchar(100) NOT NULL,
    first_name nvarchar(100) NOT NULL,
    middle_name nvarchar(100),
    specialization nvarchar(120) NOT NULL,
    phone nvarchar(30) NOT NULL,
    status varchar(20) NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'INACTIVE'))
);

CREATE TABLE ServiceCategories (
    category_id int IDENTITY(1,1) PRIMARY KEY,
    category_name nvarchar(150) NOT NULL UNIQUE CHECK (TRIM(category_name) <> ''),
    description nvarchar(max)
);

CREATE TABLE Services (
    service_id int IDENTITY(1,1) PRIMARY KEY,
    category_id int NOT NULL REFERENCES ServiceCategories,
    service_name nvarchar(150) NOT NULL CHECK (TRIM(service_name) <> ''),
    description nvarchar(max),
    price numeric(12,2) NOT NULL CHECK (price >= 0),
    duration_minutes int NOT NULL CHECK (duration_minutes > 0),
    status varchar(20) NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'INACTIVE'))
);

CREATE TABLE MasterServices (
    master_id int NOT NULL REFERENCES Masters,
    service_id int NOT NULL REFERENCES Services,
    PRIMARY KEY (master_id, service_id)
);

CREATE TABLE Schedules (
    schedule_id int IDENTITY(1,1) PRIMARY KEY,
    master_id int NOT NULL REFERENCES Masters,
    work_date date NOT NULL,
    start_time time(0) NOT NULL,
    end_time time(0) NOT NULL,
    CHECK (end_time > start_time)
);

CREATE TABLE Appointments (
    appointment_id int IDENTITY(1,1) PRIMARY KEY,
    client_id int NOT NULL REFERENCES Clients,
    master_id int NOT NULL REFERENCES Masters,
    appointment_date date NOT NULL,
    start_time time(0) NOT NULL,
    end_time time(0) NOT NULL,
    status varchar(20) NOT NULL DEFAULT 'NEW'
        CHECK (status IN ('NEW', 'CONFIRMED', 'IN_PROGRESS', 'COMPLETED', 'CANCELLED', 'NO_SHOW')),
    CHECK (end_time > start_time)
);

CREATE TABLE AppointmentServices (
    appointment_id int NOT NULL REFERENCES Appointments,
    service_id int NOT NULL REFERENCES Services,
    price_at_booking numeric(12,2) NOT NULL CHECK (price_at_booking >= 0),
    PRIMARY KEY (appointment_id, service_id)
);

CREATE TABLE Invoices (
    invoice_id int IDENTITY(1,1) PRIMARY KEY,
    appointment_id int NOT NULL UNIQUE REFERENCES Appointments,
    invoice_number nvarchar(50) NOT NULL UNIQUE CHECK (TRIM(invoice_number) <> ''),
    issued_at datetimeoffset(7) NOT NULL DEFAULT SYSUTCDATETIME()
);

CREATE TABLE Payments (
    payment_id int IDENTITY(1,1) PRIMARY KEY,
    invoice_id int NOT NULL REFERENCES Invoices,
    payment_date datetimeoffset(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    amount numeric(12,2) NOT NULL CHECK (amount > 0),
    payment_method varchar(20) NOT NULL CHECK (payment_method IN ('CASH', 'CARD', 'TRANSFER')),
    status varchar(20) NOT NULL CHECK (status IN ('PENDING', 'COMPLETED', 'FAILED'))
);

CREATE TABLE Expenses (
    expense_id int IDENTITY(1,1) PRIMARY KEY,
    recorded_by_user_id int NOT NULL REFERENCES Users,
    expense_date date NOT NULL,
    amount numeric(12,2) NOT NULL CHECK (amount > 0),
    category nvarchar(150) NOT NULL CHECK (TRIM(category) <> ''),
    description nvarchar(max)
);

CREATE TABLE AppointmentStatusHistory (
    status_history_id int IDENTITY(1,1) PRIMARY KEY,
    appointment_id int NOT NULL REFERENCES Appointments,
    previous_status varchar(20),
    new_status varchar(20) NOT NULL,
    changed_at datetimeoffset(7) NOT NULL DEFAULT SYSUTCDATETIME()
);

CREATE TABLE AuditLogs (
    audit_id int IDENTITY(1,1) PRIMARY KEY,
    user_id int REFERENCES Users,
    event_date datetimeoffset(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    entity_name sysname NOT NULL,
    entity_id int NOT NULL,
    action_type varchar(40) NOT NULL,
    old_value nvarchar(max) CHECK (old_value IS NULL OR ISJSON(old_value) = 1),
    new_value nvarchar(max) CHECK (new_value IS NULL OR ISJSON(new_value) = 1)
);

CREATE INDEX appointments_client_date_idx ON Appointments (client_id, appointment_date);
CREATE INDEX appointments_master_date_idx ON Appointments (master_id, appointment_date);
CREATE INDEX schedules_master_date_idx ON Schedules (master_id, work_date);
CREATE INDEX payments_invoice_idx ON Payments (invoice_id);
CREATE INDEX payments_status_date_idx ON Payments (status, payment_date);
CREATE INDEX expenses_date_idx ON Expenses (expense_date);
CREATE INDEX status_history_appointment_idx ON AppointmentStatusHistory (appointment_id, changed_at);

COMMIT TRANSACTION;
