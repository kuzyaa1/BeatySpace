/* BeautySpace: вся база в одном файле для SQL Server Management Studio.
   Создаёт структуру, связи, функции, процедуры, триггеры и тестовые данные.
   Если база уже существует, создание пропускается: её данные сохраняются.
   Текущие рабочие данные перенесены отдельно полной резервной копией SQL Server.
   Открытие: Файл > Открыть > Файл. Выполнение всего файла: F5.
*/
USE [master];
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;
IF DB_ID(N'BeautySpace_Docker') IS NOT NULL
BEGIN
    PRINT N'База BeautySpace_Docker уже существует. Повторное создание пропущено, данные сохранены.';
END
ELSE
BEGIN
    EXEC(N'CREATE DATABASE [BeautySpace_Docker]');

-- ===== 01_schema.sql =====

    EXEC [BeautySpace_Docker].sys.sp_executesql N'SET XACT_ABORT ON;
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
    status varchar(20) NOT NULL DEFAULT ''ACTIVE'' CHECK (status IN (''ACTIVE'', ''DISABLED''))
);

CREATE TABLE Clients (
    client_id int IDENTITY(1,1) PRIMARY KEY,
    user_id int NOT NULL UNIQUE REFERENCES Users,
    last_name nvarchar(100) NOT NULL,
    first_name nvarchar(100) NOT NULL,
    middle_name nvarchar(100),
    phone nvarchar(30) NOT NULL,
    registration_date date NOT NULL DEFAULT CAST(SYSDATETIMEOFFSET() AT TIME ZONE ''Russian Standard Time'' AS date)
);

CREATE TABLE Masters (
    master_id int IDENTITY(1,1) PRIMARY KEY,
    user_id int NOT NULL UNIQUE REFERENCES Users,
    last_name nvarchar(100) NOT NULL,
    first_name nvarchar(100) NOT NULL,
    middle_name nvarchar(100),
    specialization nvarchar(120) NOT NULL,
    phone nvarchar(30) NOT NULL,
    status varchar(20) NOT NULL DEFAULT ''ACTIVE'' CHECK (status IN (''ACTIVE'', ''INACTIVE''))
);

CREATE TABLE ServiceCategories (
    category_id int IDENTITY(1,1) PRIMARY KEY,
    category_name nvarchar(150) NOT NULL UNIQUE CHECK (TRIM(category_name) <> ''''),
    description nvarchar(max)
);

CREATE TABLE Services (
    service_id int IDENTITY(1,1) PRIMARY KEY,
    category_id int NOT NULL REFERENCES ServiceCategories,
    service_name nvarchar(150) NOT NULL CHECK (TRIM(service_name) <> ''''),
    description nvarchar(max),
    price numeric(12,2) NOT NULL CHECK (price >= 0),
    duration_minutes int NOT NULL CHECK (duration_minutes > 0),
    status varchar(20) NOT NULL DEFAULT ''ACTIVE'' CHECK (status IN (''ACTIVE'', ''INACTIVE''))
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
    status varchar(20) NOT NULL DEFAULT ''NEW''
        CHECK (status IN (''NEW'', ''CONFIRMED'', ''IN_PROGRESS'', ''COMPLETED'', ''CANCELLED'', ''NO_SHOW'')),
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
    invoice_number nvarchar(50) NOT NULL UNIQUE CHECK (TRIM(invoice_number) <> ''''),
    issued_at datetimeoffset(7) NOT NULL DEFAULT SYSUTCDATETIME()
);

CREATE TABLE Payments (
    payment_id int IDENTITY(1,1) PRIMARY KEY,
    invoice_id int NOT NULL REFERENCES Invoices,
    payment_date datetimeoffset(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    amount numeric(12,2) NOT NULL CHECK (amount > 0),
    payment_method varchar(20) NOT NULL CHECK (payment_method IN (''CASH'', ''CARD'', ''TRANSFER'')),
    status varchar(20) NOT NULL CHECK (status IN (''PENDING'', ''COMPLETED'', ''FAILED''))
);

CREATE TABLE Expenses (
    expense_id int IDENTITY(1,1) PRIMARY KEY,
    recorded_by_user_id int NOT NULL REFERENCES Users,
    expense_date date NOT NULL,
    amount numeric(12,2) NOT NULL CHECK (amount > 0),
    category nvarchar(150) NOT NULL CHECK (TRIM(category) <> ''''),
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

COMMIT TRANSACTION;';


-- ===== 02_logic.sql =====

    BEGIN TRANSACTION;
    EXEC [BeautySpace_Docker].sys.sp_executesql N'SET XACT_ABORT ON;';

    EXEC [BeautySpace_Docker].sys.sp_executesql N'CREATE OR ALTER VIEW dbo.v_appointment_details AS
SELECT a.appointment_id, a.client_id, a.master_id, a.appointment_date, a.start_time, a.end_time, a.status,
       CONCAT_WS(N'' '', c.first_name, c.last_name) AS client_name,
       CONCAT_WS(N'' '', m.first_name, m.last_name) AS master_name,
       STRING_AGG(CONVERT(nvarchar(max), s.service_name), N'', '') WITHIN GROUP (ORDER BY s.service_name) AS service_names,
       CONVERT(decimal(28,2), SUM(x.price_at_booking)) AS total_price
FROM Appointments a
JOIN Clients c ON c.client_id = a.client_id
JOIN Masters m ON m.master_id = a.master_id
JOIN AppointmentServices x ON x.appointment_id = a.appointment_id
JOIN Services s ON s.service_id = x.service_id
GROUP BY a.appointment_id, a.client_id, a.master_id, a.appointment_date, a.start_time, a.end_time,
         a.status, c.first_name, c.last_name, m.first_name, m.last_name;';

    EXEC [BeautySpace_Docker].sys.sp_executesql N'CREATE OR ALTER VIEW dbo.v_invoice_totals AS
SELECT i.invoice_id, i.invoice_number, i.issued_at, i.appointment_id, a.client_id, a.total_price,
       COALESCE(p.paid, 0) AS paid_amount, a.total_price - COALESCE(p.paid, 0) AS balance
FROM Invoices i
JOIN dbo.v_appointment_details a ON a.appointment_id = i.appointment_id
LEFT JOIN (
    SELECT invoice_id, CONVERT(decimal(28,2), SUM(amount)) AS paid
    FROM Payments WHERE status = ''COMPLETED'' GROUP BY invoice_id
) p ON p.invoice_id = i.invoice_id;';

    EXEC [BeautySpace_Docker].sys.sp_executesql N'CREATE OR ALTER VIEW dbo.v_daily_finance AS
SELECT [day], SUM(revenue) AS revenue, SUM(expenses) AS expenses, SUM(revenue - expenses) AS profit
FROM (
    SELECT CONVERT(date, SWITCHOFFSET(payment_date, ''+03:00'')) AS [day],
           amount AS revenue, CONVERT(decimal(12,2), 0) AS expenses
    FROM Payments WHERE status = ''COMPLETED''
    UNION ALL
    SELECT expense_date, 0, amount FROM Expenses
) entries GROUP BY [day];';

    EXEC [BeautySpace_Docker].sys.sp_executesql N'CREATE OR ALTER TRIGGER dbo.appointment_change_guard ON Appointments
AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;

    IF COALESCE(TRY_CONVERT(int, SESSION_CONTEXT(N''beautyspace_create_booking'')), 0) <> 1
       AND EXISTS (
           SELECT 1 FROM inserted i LEFT JOIN deleted d ON d.appointment_id = i.appointment_id
           WHERE d.appointment_id IS NULL
       )
        THROW 51000, N''Создавайте запись с услугами через процедуру create_appointment.'', 1;

    IF EXISTS (
        SELECT 1 FROM inserted i JOIN deleted d ON d.appointment_id = i.appointment_id
        WHERE i.client_id <> d.client_id OR i.master_id <> d.master_id
           OR i.appointment_date <> d.appointment_date OR i.start_time <> d.start_time OR i.end_time <> d.end_time
    )
        THROW 51000, N''Реквизиты записи фиксируются при её создании.'', 1;

    IF EXISTS (
        SELECT 1 FROM inserted i LEFT JOIN deleted d ON d.appointment_id = i.appointment_id
        WHERE (d.appointment_id IS NULL AND i.status <> ''NEW'')
           OR (d.status <> i.status AND NOT (
                (d.status = ''NEW'' AND i.status IN (''CONFIRMED'', ''CANCELLED'')) OR
                (d.status = ''CONFIRMED'' AND i.status IN (''IN_PROGRESS'', ''CANCELLED'', ''NO_SHOW'')) OR
                (d.status = ''IN_PROGRESS'' AND i.status = ''COMPLETED'')
           ))
    )
        THROW 51000, N''Недопустимый статус записи.'', 1;

    IF EXISTS (
        SELECT 1 FROM inserted i LEFT JOIN deleted d ON d.appointment_id = i.appointment_id
        WHERE d.appointment_id IS NULL AND NOT EXISTS (
            SELECT 1 FROM Schedules s WITH (UPDLOCK, HOLDLOCK)
            WHERE s.master_id = i.master_id AND s.work_date = i.appointment_date
              AND s.start_time <= i.start_time AND s.end_time >= i.end_time
        )
    )
        THROW 51000, N''Запись выходит за пределы смены мастера.'', 1;

    IF EXISTS (
        SELECT 1 FROM inserted i LEFT JOIN deleted d ON d.appointment_id = i.appointment_id
        JOIN Appointments a WITH (UPDLOCK, HOLDLOCK)
          ON a.master_id = i.master_id AND a.appointment_date = i.appointment_date
         AND a.appointment_id <> i.appointment_id AND a.start_time < i.end_time AND i.start_time < a.end_time
        WHERE d.appointment_id IS NULL AND a.status NOT IN (''CANCELLED'', ''NO_SHOW'')
    )
        THROW 51001, N''Это время уже занято.'', 1;

    INSERT INTO AppointmentStatusHistory (appointment_id, previous_status, new_status)
    SELECT i.appointment_id, d.status, i.status
    FROM inserted i LEFT JOIN deleted d ON d.appointment_id = i.appointment_id
    WHERE d.appointment_id IS NULL OR d.status <> i.status;
END;';

    EXEC [BeautySpace_Docker].sys.sp_executesql N'CREATE OR ALTER TRIGGER dbo.schedule_overlap_guard ON Schedules
AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1 FROM inserted i
        JOIN Schedules s WITH (UPDLOCK, HOLDLOCK)
          ON s.master_id = i.master_id AND s.work_date = i.work_date AND s.schedule_id <> i.schedule_id
         AND s.start_time < i.end_time AND i.start_time < s.end_time
    )
        THROW 51001, N''Смены мастера пересекаются.'', 1;

    IF EXISTS (
        SELECT 1 FROM deleted d JOIN Appointments a WITH (UPDLOCK, HOLDLOCK)
          ON a.master_id = d.master_id AND a.appointment_date = d.work_date
        WHERE a.status IN (''NEW'', ''CONFIRMED'', ''IN_PROGRESS'') AND NOT EXISTS (
            SELECT 1 FROM Schedules s
            WHERE s.master_id = a.master_id AND s.work_date = a.appointment_date
              AND s.start_time <= a.start_time AND s.end_time >= a.end_time
        )
    )
        THROW 51000, N''Изменение смены оставляет запись без рабочего времени.'', 1;
END;';

    EXEC [BeautySpace_Docker].sys.sp_executesql N'CREATE OR ALTER TRIGGER dbo.appointment_service_guard ON AppointmentServices
AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1 FROM Appointments a WITH (UPDLOCK, HOLDLOCK)
        JOIN (SELECT appointment_id FROM inserted UNION SELECT appointment_id FROM deleted) x
          ON x.appointment_id = a.appointment_id
        WHERE a.status NOT IN (''NEW'', ''CONFIRMED'')
    )
        THROW 51000, N''Состав записи зафиксирован.'', 1;
    IF EXISTS (
        SELECT 1 FROM inserted i JOIN Appointments a ON a.appointment_id = i.appointment_id
        WHERE NOT EXISTS (
            SELECT 1 FROM MasterServices ms WHERE ms.master_id = a.master_id AND ms.service_id = i.service_id
        )
    )
        THROW 51000, N''Мастер не выполняет эту услугу.'', 1;
    IF EXISTS (
        SELECT 1 FROM deleted d WHERE NOT EXISTS (
            SELECT 1 FROM AppointmentServices x WHERE x.appointment_id = d.appointment_id
        )
    )
        THROW 51000, N''Запись должна содержать хотя бы одну услугу.'', 1;
END;';

    EXEC [BeautySpace_Docker].sys.sp_executesql N'CREATE OR ALTER TRIGGER dbo.invoice_completed_appointment ON Invoices
AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1 FROM inserted i
        JOIN Appointments a WITH (UPDLOCK, HOLDLOCK) ON a.appointment_id = i.appointment_id
        WHERE a.status <> ''COMPLETED''
    ) OR EXISTS (
        SELECT 1 FROM inserted i JOIN deleted d ON d.invoice_id = i.invoice_id
        WHERE i.appointment_id <> d.appointment_id
    )
        THROW 51000, N''Счёт выставляется по завершённой записи и сохраняет связь с ней.'', 1;
END;';

    EXEC [BeautySpace_Docker].sys.sp_executesql N'CREATE OR ALTER TRIGGER dbo.payment_balance_guard ON Payments
AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted WHERE status = ''COMPLETED'')
        THROW 51000, N''Проведённый платёж зафиксирован.'', 1;

    DECLARE @locked_invoice int;
    SELECT @locked_invoice = v.invoice_id
    FROM Invoices v WITH (UPDLOCK, HOLDLOCK)
    JOIN (SELECT DISTINCT invoice_id FROM inserted WHERE status = ''COMPLETED'') i ON i.invoice_id = v.invoice_id;

    IF EXISTS (
        SELECT 1 FROM inserted i JOIN dbo.v_invoice_totals v ON v.invoice_id = i.invoice_id
        WHERE i.status = ''COMPLETED'' AND v.balance < 0
    )
        THROW 51000, N''Сумма превышает остаток по счёту.'', 1;
END;';

    EXEC [BeautySpace_Docker].sys.sp_executesql N'CREATE OR ALTER PROCEDURE dbo.create_appointment
    @client_id int, @master_id int, @appointment_date date, @start_time time(0),
    @service_ids nvarchar(max), @id int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF ISJSON(@service_ids) <> 1 OR LEFT(LTRIM(@service_ids), 1) <> N''[''
        THROW 51000, N''Укажите список услуг.'', 1;

    DECLARE @requested table (service_id int);
    INSERT INTO @requested SELECT TRY_CONVERT(int, [value]) FROM OPENJSON(@service_ids);
    IF NOT EXISTS (SELECT 1 FROM @requested) OR EXISTS (
        SELECT 1 FROM @requested GROUP BY service_id HAVING service_id IS NULL OR COUNT(*) > 1
    )
        THROW 51000, N''Укажите уникальные идентификаторы услуг.'', 1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @lock_result int, @lock_name nvarchar(255) =
            CONCAT(N''booking:'', @master_id, N'':'', CONVERT(char(10), @appointment_date, 23));
        EXEC @lock_result = sys.sp_getapplock @Resource = @lock_name, @LockMode = ''Exclusive'',
            @LockOwner = ''Transaction'', @LockTimeout = 5000;
        IF @lock_result < 0 THROW 51002, N''Расписание занято другой операцией.'', 1;

        IF NOT EXISTS (SELECT 1 FROM Masters WITH (HOLDLOCK) WHERE master_id = @master_id AND status = ''ACTIVE'')
            THROW 51000, N''Мастер недоступен.'', 1;
        DECLARE @items table (service_id int PRIMARY KEY, price decimal(12,2), duration_minutes int);
        INSERT INTO @items
        SELECT s.service_id, s.price, s.duration_minutes
        FROM Services s WITH (HOLDLOCK)
        JOIN MasterServices ms WITH (HOLDLOCK) ON ms.service_id = s.service_id AND ms.master_id = @master_id
        JOIN @requested r ON r.service_id = s.service_id
        WHERE s.status = ''ACTIVE'';
        IF (SELECT COUNT(*) FROM @items) <> (SELECT COUNT(*) FROM @requested)
            THROW 51000, N''Мастер не выполняет одну из выбранных услуг.'', 1;

        DECLARE @start_seconds int = DATEDIFF(second, CAST(''00:00:00'' AS time), @start_time);
        DECLARE @duration bigint = (SELECT SUM(CONVERT(bigint, duration_minutes)) FROM @items);
        IF @start_seconds + 60 * @duration >= 86400
            THROW 51000, N''Запись должна завершаться в тот же день.'', 1;
        DECLARE @end_time time(0) = CONVERT(time(0), DATEADD(second, @start_seconds + CONVERT(int, 60 * @duration), CAST(@appointment_date AS datetime2)));

        EXEC sys.sp_set_session_context @key = N''beautyspace_create_booking'', @value = 1;
        INSERT INTO Appointments (client_id, master_id, appointment_date, start_time, end_time)
        VALUES (@client_id, @master_id, @appointment_date, @start_time, @end_time);
        SET @id = CONVERT(int, SCOPE_IDENTITY());
        EXEC sys.sp_set_session_context @key = N''beautyspace_create_booking'', @value = NULL;
        INSERT INTO AppointmentServices (appointment_id, service_id, price_at_booking)
        SELECT @id, service_id, price FROM @items;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        EXEC sys.sp_set_session_context @key = N''beautyspace_create_booking'', @value = NULL;
        THROW;
    END CATCH;
END;';

    EXEC [BeautySpace_Docker].sys.sp_executesql N'CREATE OR ALTER PROCEDURE dbo.issue_invoice @appointment_id int, @id int OUTPUT AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO Invoices (appointment_id, invoice_number)
    VALUES (@appointment_id, CONCAT(N''BS-'', @appointment_id));
    SET @id = CONVERT(int, SCOPE_IDENTITY());
END;';

    EXEC [BeautySpace_Docker].sys.sp_executesql N'CREATE OR ALTER PROCEDURE dbo.register_payment
    @invoice_id int, @amount decimal(12,2), @method varchar(20), @actor int AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @locked int;
        SELECT @locked = invoice_id FROM Invoices WITH (UPDLOCK, HOLDLOCK) WHERE invoice_id = @invoice_id;
        IF @locked IS NULL THROW 51000, N''Счёт не найден.'', 1;
        INSERT INTO Payments (invoice_id, amount, payment_method, status)
        VALUES (@invoice_id, @amount, @method, ''COMPLETED'');
        INSERT INTO AuditLogs (user_id, entity_name, entity_id, action_type)
        VALUES (@actor, N''payments'', CONVERT(int, SCOPE_IDENTITY()), ''CREATED'');
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;';

    COMMIT TRANSACTION;

-- ===== 03_seed.sql =====

    EXEC [BeautySpace_Docker].sys.sp_executesql N'SET XACT_ABORT ON;
BEGIN TRANSACTION;
DECLARE @today date = CONVERT(date, SWITCHOFFSET(SYSDATETIMEOFFSET(), ''+03:00''));

INSERT INTO Roles (role_code, role_name) VALUES
(''CLIENT'', N''Клиент''), (''MASTER'', N''Мастер''), (''MANAGER'', N''Управляющий''),
(''DIRECTOR'', N''Директор''), (''ADMIN'', N''Администратор БД'');

-- ASP.NET Core Identity V3 hashes. Each demo account has its own password, listed in README.txt and README-technical.md.
INSERT INTO Users (role_id, login, password_hash, email)
SELECT r.role_id, fixture.login, fixture.password_hash, CONCAT(fixture.login, N''@example.test'')
FROM (VALUES
    (N''client'', ''CLIENT'', N''AQAAAAIAAYagAAAAEPWuGfrDbql0HACRkk7br2hxsxzySxtbiw+rIQAz1c1M+nF2xj3TbKHcPzNlGOna2A==''),
    (N''client2'', ''CLIENT'', N''AQAAAAIAAYagAAAAEHn9wGxZ2N8KdT4yMU2xa927HHf4NhF80d8HG1q+XMSIX8p7QIzy2ealzGTLCngQQQ==''),
    (N''master'', ''MASTER'', N''AQAAAAIAAYagAAAAEKt1+ZjvnVh+hh1dNKsrnrHNuWgrGbEzqr/dxChZCBFf+5999zy/z4mi0z/9/cHipw==''),
    (N''master2'', ''MASTER'', N''AQAAAAIAAYagAAAAECAcoLjiEC0QPOKrR5ZjRiFKN2yyeaTfgqZRqskn+IqDu2YDwuCcu40cOucICGK5fg==''),
    (N''manager'', ''MANAGER'', N''AQAAAAIAAYagAAAAEIPgqWmd1GWgXOgS9HBdWoUv/sYqRljBrNeG6qlohsLijRB+V5mIzhnyDSnkPbIxag==''),
    (N''director'', ''DIRECTOR'', N''AQAAAAIAAYagAAAAEFCN7pBUE4TqLLFWtMWaCAbTHxoTsHn8CmGkNzh7/EMYQVrQtenODejkp94Cv9HnLg==''),
    (N''admin'', ''ADMIN'', N''AQAAAAIAAYagAAAAEKwCFrBjEFtr9ghklMSa4AqSWqpxXeUmyZp17t1OEgiH3fcw3Fk4iLGOy+a575E7Ww=='')
) fixture(login, role_code, password_hash)
JOIN Roles r ON r.role_code = fixture.role_code;

INSERT INTO Clients (user_id, first_name, last_name, phone)
SELECT u.user_id, n.first_name, n.last_name, n.phone
FROM Users u
JOIN (VALUES (N''client'', N''Анна'', N''Волкова'', N''+70000000001''),
             (N''client2'', N''Мария'', N''Орлова'', N''+70000000002''))
    n(login, first_name, last_name, phone) ON n.login = u.login;

INSERT INTO Masters (user_id, first_name, last_name, specialization, phone)
SELECT u.user_id, n.first_name, n.last_name, n.specialization, n.phone
FROM Users u
JOIN (VALUES (N''master'', N''Елена'', N''Соколова'', N''Стилист'', N''+70000000003''),
             (N''master2'', N''Ирина'', N''Лебедева'', N''Ногтевой сервис'', N''+70000000004''))
    n(login, first_name, last_name, specialization, phone) ON n.login = u.login;

INSERT INTO ServiceCategories (category_name, description) VALUES
(N''Волосы'', N''Стрижка и укладка''), (N''Ногти'', N''Маникюр и уход'');

INSERT INTO Services (category_id, service_name, description, price, duration_minutes)
SELECT c.category_id, s.service_name, s.description, s.price, s.duration
FROM ServiceCategories c
JOIN (VALUES
    (N''Волосы'', N''Стрижка'', N''Подбор формы и стрижка'', 1500, 45),
    (N''Волосы'', N''Укладка'', N''Укладка после стрижки'', 1200, 30),
    (N''Ногти'', N''Маникюр'', N''Обработка ногтей и уход'', 1800, 60)
) s(category_name, service_name, description, price, duration) ON s.category_name = c.category_name;

INSERT INTO MasterServices (master_id, service_id)
SELECT m.master_id, s.service_id
FROM Masters m JOIN Users u ON u.user_id = m.user_id
CROSS JOIN Services s JOIN ServiceCategories c ON c.category_id = s.category_id
WHERE (u.login = N''master'' AND c.category_name = N''Волосы'')
   OR (u.login = N''master2'' AND c.category_name = N''Ногти'');

INSERT INTO Schedules (master_id, work_date, start_time, end_time)
SELECT m.master_id, DATEADD(day, d.offset_days, @today), ''09:00'', ''18:00''
FROM Masters m
CROSS JOIN (VALUES (-1),(0),(1),(2),(3),(4),(5),(6),(7),(8),(9),(10),(11),(12),(13),(14)) d(offset_days);

DECLARE @client int = (SELECT c.client_id FROM Clients c JOIN Users u ON u.user_id = c.user_id WHERE u.login = N''client'');
DECLARE @master int = (SELECT m.master_id FROM Masters m JOIN Users u ON u.user_id = m.user_id WHERE u.login = N''master'');
DECLARE @services nvarchar(max) = (SELECT CONCAT(N''['', STRING_AGG(CONVERT(nvarchar(max), service_id), N'',''), N'']'')
    FROM MasterServices WHERE master_id = @master);
DECLARE @yesterday date = DATEADD(day, -1, @today), @tomorrow date = DATEADD(day, 1, @today);
DECLARE @booking_id int, @invoice_id int;

EXEC dbo.create_appointment @client, @master, @yesterday, ''10:00'', @services, @booking_id OUTPUT;
UPDATE Appointments SET status = ''CONFIRMED'' WHERE appointment_id = @booking_id;
UPDATE Appointments SET status = ''IN_PROGRESS'' WHERE appointment_id = @booking_id;
UPDATE Appointments SET status = ''COMPLETED'' WHERE appointment_id = @booking_id;
EXEC dbo.issue_invoice @booking_id, @invoice_id OUTPUT;
INSERT INTO Payments (invoice_id, amount, payment_method, status)
VALUES (@invoice_id, 1200, ''CARD'', ''COMPLETED''), (@invoice_id, 900, ''CASH'', ''COMPLETED'');
EXEC dbo.create_appointment @client, @master, @tomorrow, ''11:00'', @services, @booking_id OUTPUT;

INSERT INTO Expenses (recorded_by_user_id, expense_date, amount, category, description)
SELECT user_id, @today, 450, N''Материалы'', N''Расходные материалы''
FROM Users WHERE login = N''manager'';

COMMIT TRANSACTION;';


-- ===== 04_verify.sql =====

    EXEC [BeautySpace_Docker].sys.sp_executesql N'SET NOCOUNT ON;

IF (SELECT COUNT(*) FROM sys.tables WHERE schema_id = SCHEMA_ID(N''dbo'')) <> 15
    THROW 51999, N''Должно быть 15 предметных таблиц.'', 1;
IF (SELECT COUNT(*) FROM Roles) <> 5
    THROW 51999, N''Должно быть пять ролей.'', 1;

DECLARE @invoice_id int, @completed int;
SELECT @invoice_id = invoice_id, @completed = appointment_id
FROM dbo.v_invoice_totals WHERE total_price = 2700 AND paid_amount = 2100 AND balance = 600;
IF @invoice_id IS NULL OR (SELECT SUM(profit) FROM dbo.v_daily_finance) <> 1650
    THROW 51999, N''Суммы демонстрационного счёта и отчёта расходятся.'', 1;
IF (SELECT COUNT(*) FROM AppointmentStatusHistory WHERE appointment_id = @completed) <> 4
    THROW 51999, N''История статусов неполная.'', 1;

DECLARE @appointment_id int, @client_id int, @master_id int, @date date, @start time(0), @id int;
SELECT @appointment_id = appointment_id, @client_id = client_id, @master_id = master_id,
       @date = appointment_date, @start = start_time FROM Appointments WHERE status = ''NEW'';
DECLARE @services nvarchar(max) = (SELECT CONCAT(N''['', STRING_AGG(CONVERT(nvarchar(max), service_id), N'',''), N'']'')
    FROM AppointmentServices WHERE appointment_id = @appointment_id);
DECLARE @wrong_service nvarchar(max) = (SELECT CONCAT(N''['',service_id,N'']'') FROM Services WHERE service_name = N''Маникюр'');
DECLARE @manager int = (SELECT user_id FROM Users WHERE login = N''manager'');

BEGIN TRY
    INSERT INTO Appointments (client_id, master_id, appointment_date, start_time, end_time)
    VALUES (@client_id, @master_id, @date, ''15:00'', ''15:30'');
    THROW 51999, N''Принята запись без состава.'', 1;
END TRY BEGIN CATCH
    IF ERROR_NUMBER() <> 51000 THROW;
END CATCH;

BEGIN TRY
    EXEC dbo.create_appointment @client_id, @master_id, @date, @start, @services, @id OUTPUT;
    THROW 51999, N''Пересечение принято.'', 1;
END TRY BEGIN CATCH
    IF ERROR_NUMBER() <> 51001 THROW;
END CATCH;

BEGIN TRY
    EXEC dbo.create_appointment @client_id, @master_id, @date, ''08:00'', @services, @id OUTPUT;
    THROW 51999, N''Запись вне смены принята.'', 1;
END TRY BEGIN CATCH
    IF ERROR_NUMBER() <> 51000 THROW;
END CATCH;

BEGIN TRY
    EXEC dbo.create_appointment @client_id, @master_id, @date, ''15:00'', @wrong_service, @id OUTPUT;
    THROW 51999, N''Чужая услуга принята.'', 1;
END TRY BEGIN CATCH
    IF ERROR_NUMBER() <> 51000 THROW;
END CATCH;

BEGIN TRY
    EXEC dbo.issue_invoice @appointment_id, @id OUTPUT;
    THROW 51999, N''Выставлен счёт по незавершённой записи.'', 1;
END TRY BEGIN CATCH
    IF ERROR_NUMBER() <> 51000 THROW;
END CATCH;

BEGIN TRY
    EXEC dbo.issue_invoice @completed, @id OUTPUT;
    THROW 51999, N''Выставлен повторный счёт.'', 1;
END TRY BEGIN CATCH
    IF ERROR_NUMBER() NOT IN (2601, 2627) THROW;
END CATCH;

BEGIN TRY
    EXEC dbo.register_payment @invoice_id, 601, ''CARD'', @manager;
    THROW 51999, N''Переплата принята.'', 1;
END TRY BEGIN CATCH
    IF ERROR_NUMBER() <> 51000 THROW;
END CATCH;

BEGIN TRY
    UPDATE Appointments SET status = ''COMPLETED'' WHERE appointment_id = @appointment_id;
    THROW 51999, N''Принят неверный переход статуса.'', 1;
END TRY BEGIN CATCH
    IF ERROR_NUMBER() <> 51000 THROW;
END CATCH;

BEGIN TRANSACTION;
EXEC dbo.register_payment @invoice_id, 0.01, ''CARD'', @manager;
IF NOT EXISTS (SELECT 1 FROM dbo.v_invoice_totals WHERE invoice_id = @invoice_id AND balance = 599.99)
    THROW 51999, N''Остаток потерял точность до копейки.'', 1;
ROLLBACK TRANSACTION;

PRINT N''Проверки SQL Server пройдены: структура, история, записи, счета, платежи и отчёт.'';';


-- ===== 05_admin.sql =====

    EXEC [BeautySpace_Docker].sys.sp_executesql N'SET XACT_ABORT ON;
BEGIN TRANSACTION;

IF SCHEMA_ID(N''admin'') IS NULL
    EXEC(N''CREATE SCHEMA admin AUTHORIZATION dbo'');

IF COL_LENGTH(N''Users'', N''email'') < 3000
    ALTER TABLE Users ALTER COLUMN email nvarchar(1500) NOT NULL;
IF COL_LENGTH(N''Clients'', N''phone'') < 1024
    ALTER TABLE Clients ALTER COLUMN phone nvarchar(512) NOT NULL;
IF COL_LENGTH(N''Masters'', N''phone'') < 1024
    ALTER TABLE Masters ALTER COLUMN phone nvarchar(512) NOT NULL;
IF COL_LENGTH(N''Clients'', N''first_name'') < 1536
BEGIN
    ALTER TABLE Clients ALTER COLUMN first_name nvarchar(768) NOT NULL;
    ALTER TABLE Clients ALTER COLUMN last_name nvarchar(768) NOT NULL;
    ALTER TABLE Clients ALTER COLUMN middle_name nvarchar(768) NULL;
END;
IF COL_LENGTH(N''Masters'', N''first_name'') < 1536
BEGIN
    ALTER TABLE Masters ALTER COLUMN first_name nvarchar(768) NOT NULL;
    ALTER TABLE Masters ALTER COLUMN last_name nvarchar(768) NOT NULL;
    ALTER TABLE Masters ALTER COLUMN middle_name nvarchar(768) NULL;
END;
IF COL_LENGTH(N''Users'', N''session_version'') IS NULL
    ALTER TABLE Users ADD session_version int NOT NULL CONSTRAINT DF_users_session_version DEFAULT (0);

IF OBJECT_ID(N''admin.Settings'', N''U'') IS NULL
BEGIN
    CREATE TABLE admin.Settings (
        setting_id int PRIMARY KEY CHECK (setting_id = 1),
        backup_enabled bit NOT NULL,
        backup_hour int NOT NULL CHECK (backup_hour BETWEEN 0 AND 23),
        retention_days int NOT NULL CHECK (retention_days BETWEEN 1 AND 365),
        archive_enabled bit NOT NULL,
        archive_after_days int NOT NULL CHECK (archive_after_days BETWEEN 1 AND 3650),
        encryption_algorithm varchar(20) NOT NULL CHECK (encryption_algorithm IN (''AES-128-GCM'',''AES-256-GCM''))
    );
    INSERT INTO admin.Settings VALUES (1, 0, 2, 30, 0, 365, ''AES-256-GCM'');
END;

IF OBJECT_ID(N''admin.RolePermissions'', N''U'') IS NULL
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
    (''CLIENT'',''BOOKING_READ'',1), (''CLIENT'',''BOOKING_CREATE'',1), (''CLIENT'',''BOOKING_STATUS'',1),
    (''CLIENT'',''INVOICE_READ'',1), (''CLIENT'',''ARCHIVE_READ'',0),
    (''MASTER'',''BOOKING_READ'',1), (''MASTER'',''BOOKING_STATUS'',1), (''MASTER'',''ARCHIVE_READ'',0),
    (''MANAGER'',''BOOKING_READ'',1), (''MANAGER'',''BOOKING_CREATE'',1), (''MANAGER'',''BOOKING_STATUS'',1),
    (''MANAGER'',''CATALOG_WRITE'',1), (''MANAGER'',''INVOICE_READ'',1), (''MANAGER'',''INVOICE_WRITE'',1),
    (''MANAGER'',''PAYMENT_WRITE'',1), (''MANAGER'',''EXPENSE_WRITE'',1), (''MANAGER'',''ARCHIVE_READ'',1),
    (''DIRECTOR'',''FINANCE_READ'',1)
) p(role_code, permission_code, enabled) ON p.role_code = r.role_code
WHERE NOT EXISTS (
    SELECT 1 FROM admin.RolePermissions rp WHERE rp.role_id = r.role_id AND rp.permission_code = p.permission_code
);

IF OBJECT_ID(N''admin.Backups'', N''U'') IS NULL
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
           WHERE object_id=OBJECT_ID(N''admin.Backups'') AND name=N''recovery_database'' AND is_nullable=0)
    ALTER TABLE admin.Backups ALTER COLUMN recovery_database nvarchar(128) NULL;

IF OBJECT_ID(N''admin.ArchivedAppointments'', N''U'') IS NULL
BEGIN
    CREATE TABLE admin.ArchivedAppointments (
        appointment_id int PRIMARY KEY REFERENCES Appointments(appointment_id),
        archived_at datetimeoffset(7) NOT NULL DEFAULT SYSUTCDATETIME(),
        reopened_at datetimeoffset(7),
        payload nvarchar(max) NOT NULL
    );
END;

IF COL_LENGTH(N''admin.ArchivedAppointments'', N''reopened_at'') IS NULL
    ALTER TABLE admin.ArchivedAppointments ADD reopened_at datetimeoffset(7);

COMMIT TRANSACTION;';


-- ===== 06_account_passwords.sql =====

    EXEC [BeautySpace_Docker].sys.sp_executesql N'SET XACT_ABORT ON;
BEGIN TRANSACTION;

-- Rotate only the original shared demo credentials. Later password changes are preserved.
DECLARE @changed TABLE (user_id int);
UPDATE u SET password_hash = p.new_hash, session_version = u.session_version + 1
OUTPUT inserted.user_id INTO @changed
FROM Users u JOIN (VALUES
    (N''client'', N''AQAAAAIAAYagAAAAEJRqJS/HnTIDy37zvRDSHz4rHz7o+j8SkblTTs6sHax8JxtjPKq/eUlSflHwgQg2GQ=='', N''AQAAAAIAAYagAAAAEGP18nKIiOHC/RTirBAObKieMzNE9Kym+KbIDt8SI4kPBABItx5o/USJaOfOwSLSDg==''),
    (N''client2'', N''AQAAAAIAAYagAAAAELi/yYdjEWuFwo6rB/531lS8m2pnT8sKsTWgKcK8c36wwr42rWEep2v91cGMzmE4Ig=='', N''AQAAAAIAAYagAAAAEBSICQCHYJvnCo82aY7G9NavFEhadpQ94WCYJQu9mVacOmvw9PokPKnBxWMYU3mMyg==''),
    (N''master'', N''AQAAAAIAAYagAAAAEFPJv2CJNnEHmiwR5TYvGR/NZyEScdJnkQEN6uVVUpaLbGyIlsPIpQJsfAS92OEtIg=='', N''AQAAAAIAAYagAAAAEEQ5YvPtsfOmcrZPLX+taRY1Cie7MObNO/YQW1e6wlFRsnhIAfQEUhjdMvJ5Z5m6yg==''),
    (N''master2'', N''AQAAAAIAAYagAAAAELcZ24xRYB+4L2Oc8bZ+UBVn9TVxAUCXhrbKCgHF+j1cNg2ULo/C6tGX5CXuw8+2Dw=='', N''AQAAAAIAAYagAAAAEMcgf7ADsAAPFK5mvLs5NNJk5Y7ErqYtL0utUZc5A3jAeWREgR9JIW04bwnC9MjBAw==''),
    (N''manager'', N''AQAAAAIAAYagAAAAEN+CL/QXTL2EXsWhudPJGxWd4fD2Kf7vqBYGMQ60EEWlte3rCrVRGNhArfkB3SohMw=='', N''AQAAAAIAAYagAAAAEMGCVuSQtNuz0/ogJKbIMCNGNMud7AlsHjwO70Q9x48OMkxKRMk6nw1MzoNJlHqblA==''),
    (N''director'', N''AQAAAAIAAYagAAAAEN2kOeqRiERKuKyL7UXk1XHQaaGErccVKUtDoDN9UyXysw9ZGut7WoLoVAAXVwv1aw=='', N''AQAAAAIAAYagAAAAEHpLs0U10e/oH17gpO444DPi7Cvw8qT/Qs0phHTp89bUfplL1B5V+4yqOlaq6MXNNQ==''),
    (N''admin'', N''AQAAAAIAAYagAAAAEJz4hHvMFJtMAZIoBwe7R6FCRfGQP01DMa1C2Ih8qZeadDPZk9Mj25A7N5NcrTXVvQ=='', N''AQAAAAIAAYagAAAAEK0NG3ze0G4T7ur+FbUwa4js3S5XZSBXD927lVuJxCxbGgux8/YOiw9yrqgjBH2U3A=='')
) p(login, old_hash, new_hash) ON p.login = u.login AND p.old_hash = u.password_hash;

INSERT INTO AuditLogs (user_id, entity_name, entity_id, action_type)
SELECT NULL, N''users'', user_id, ''DEMO_PASSWORD_ROTATED'' FROM @changed;
COMMIT TRANSACTION;';


-- ===== 07_database_admin.sql =====

    EXEC [BeautySpace_Docker].sys.sp_executesql N'SET XACT_ABORT ON;
BEGIN TRANSACTION;
-- Upgrade known course credentials once. Preserve later password changes.
DECLARE @changed TABLE (user_id int);
UPDATE u SET password_hash=p.new_hash, session_version=u.session_version+1
OUTPUT inserted.user_id INTO @changed
FROM Users u JOIN (VALUES
    (N''client'',N''AQAAAAIAAYagAAAAEGP18nKIiOHC/RTirBAObKieMzNE9Kym+KbIDt8SI4kPBABItx5o/USJaOfOwSLSDg=='',N''AQAAAAIAAYagAAAAEPWuGfrDbql0HACRkk7br2hxsxzySxtbiw+rIQAz1c1M+nF2xj3TbKHcPzNlGOna2A==''),
    (N''client2'',N''AQAAAAIAAYagAAAAEBSICQCHYJvnCo82aY7G9NavFEhadpQ94WCYJQu9mVacOmvw9PokPKnBxWMYU3mMyg=='',N''AQAAAAIAAYagAAAAEHn9wGxZ2N8KdT4yMU2xa927HHf4NhF80d8HG1q+XMSIX8p7QIzy2ealzGTLCngQQQ==''),
    (N''master'',N''AQAAAAIAAYagAAAAEEQ5YvPtsfOmcrZPLX+taRY1Cie7MObNO/YQW1e6wlFRsnhIAfQEUhjdMvJ5Z5m6yg=='',N''AQAAAAIAAYagAAAAEKt1+ZjvnVh+hh1dNKsrnrHNuWgrGbEzqr/dxChZCBFf+5999zy/z4mi0z/9/cHipw==''),
    (N''master2'',N''AQAAAAIAAYagAAAAEMcgf7ADsAAPFK5mvLs5NNJk5Y7ErqYtL0utUZc5A3jAeWREgR9JIW04bwnC9MjBAw=='',N''AQAAAAIAAYagAAAAECAcoLjiEC0QPOKrR5ZjRiFKN2yyeaTfgqZRqskn+IqDu2YDwuCcu40cOucICGK5fg==''),
    (N''manager'',N''AQAAAAIAAYagAAAAEMGCVuSQtNuz0/ogJKbIMCNGNMud7AlsHjwO70Q9x48OMkxKRMk6nw1MzoNJlHqblA=='',N''AQAAAAIAAYagAAAAEIPgqWmd1GWgXOgS9HBdWoUv/sYqRljBrNeG6qlohsLijRB+V5mIzhnyDSnkPbIxag==''),
    (N''director'',N''AQAAAAIAAYagAAAAEHpLs0U10e/oH17gpO444DPi7Cvw8qT/Qs0phHTp89bUfplL1B5V+4yqOlaq6MXNNQ=='',N''AQAAAAIAAYagAAAAEFCN7pBUE4TqLLFWtMWaCAbTHxoTsHn8CmGkNzh7/EMYQVrQtenODejkp94Cv9HnLg==''),
    (N''admin'',N''AQAAAAIAAYagAAAAEK0NG3ze0G4T7ur+FbUwa4js3S5XZSBXD927lVuJxCxbGgux8/YOiw9yrqgjBH2U3A=='',N''AQAAAAIAAYagAAAAEKwCFrBjEFtr9ghklMSa4AqSWqpxXeUmyZp17t1OEgiH3fcw3Fk4iLGOy+a575E7Ww=='')
) p(login,old_hash,new_hash) ON p.login=u.login AND p.old_hash=u.password_hash;
INSERT INTO AuditLogs (user_id,entity_name,entity_id,action_type)
SELECT NULL,N''users'',user_id,''DEMO_PASSWORD_ROTATED'' FROM @changed;
UPDATE Roles SET role_name=N''Администратор БД''
WHERE role_code=''ADMIN'' AND role_name<>N''Администратор БД'';
COMMIT TRANSACTION;';


-- ===== 08_reporting.sql =====

    BEGIN TRANSACTION;
    EXEC [BeautySpace_Docker].sys.sp_executesql N'SET XACT_ABORT ON;';

    EXEC [BeautySpace_Docker].sys.sp_executesql N'CREATE OR ALTER FUNCTION dbo.fn_booking_total(@appointment_id int)
RETURNS decimal(28,2)
AS
BEGIN
    RETURN COALESCE((SELECT SUM(CONVERT(decimal(28,2),price_at_booking))
                    FROM AppointmentServices WHERE appointment_id=@appointment_id),0);
END;';

    EXEC [BeautySpace_Docker].sys.sp_executesql N'CREATE OR ALTER FUNCTION dbo.fn_invoice_balance(@invoice_id int)
RETURNS decimal(28,2)
AS
BEGIN
    DECLARE @total decimal(28,2) = (
        SELECT dbo.fn_booking_total(appointment_id) FROM Invoices WHERE invoice_id=@invoice_id);
    RETURN @total - COALESCE((SELECT SUM(CONVERT(decimal(28,2),amount)) FROM Payments
                             WHERE invoice_id=@invoice_id AND status=''COMPLETED''),0);
END;';

    EXEC [BeautySpace_Docker].sys.sp_executesql N'CREATE OR ALTER FUNCTION dbo.fn_finance_period(@date_from date, @date_to date)
RETURNS TABLE
AS RETURN (
    SELECT [day],revenue,expenses,profit FROM dbo.v_daily_finance WHERE [day] BETWEEN @date_from AND @date_to
);';

    EXEC [BeautySpace_Docker].sys.sp_executesql N'INSERT INTO admin.RolePermissions (role_id,permission_code,enabled)
SELECT r.role_id,p.permission_code,1 FROM Roles r JOIN (VALUES
    (''MASTER'',''SCHEDULE_READ''),(''MANAGER'',''SCHEDULE_READ''),(''MANAGER'',''SCHEDULE_WRITE'')
) p(role_code,permission_code) ON p.role_code=r.role_code
WHERE NOT EXISTS (SELECT 1 FROM admin.RolePermissions x WHERE x.role_id=r.role_id AND x.permission_code=p.permission_code);';

    COMMIT TRANSACTION;
END;
GO
USE [BeautySpace_Docker];
GO
SELECT DB_NAME() AS [База данных], s.name AS [Схема], t.name AS [Таблица],
       SUM(CASE WHEN p.index_id IN (0,1) THEN p.rows ELSE 0 END) AS [Строк]
FROM sys.tables t
JOIN sys.schemas s ON s.schema_id=t.schema_id
JOIN sys.partitions p ON p.object_id=t.object_id
WHERE t.is_ms_shipped=0
GROUP BY s.name,t.name
ORDER BY s.name,t.name;
SELECT fk.name AS [Внешний ключ],
       OBJECT_SCHEMA_NAME(fk.parent_object_id)+N'.'+OBJECT_NAME(fk.parent_object_id) AS [Дочерняя таблица],
       OBJECT_SCHEMA_NAME(fk.referenced_object_id)+N'.'+OBJECT_NAME(fk.referenced_object_id) AS [Родительская таблица]
FROM sys.foreign_keys fk ORDER BY [Дочерняя таблица];
GO
