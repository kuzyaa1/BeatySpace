SET XACT_ABORT ON;
BEGIN TRANSACTION;
GO

CREATE OR ALTER VIEW dbo.v_appointment_details AS
SELECT a.appointment_id, a.client_id, a.master_id, a.appointment_date, a.start_time, a.end_time, a.status,
       CONCAT_WS(N' ', c.first_name, c.last_name) AS client_name,
       CONCAT_WS(N' ', m.first_name, m.last_name) AS master_name,
       STRING_AGG(CONVERT(nvarchar(max), s.service_name), N', ') WITHIN GROUP (ORDER BY s.service_name) AS service_names,
       CONVERT(decimal(28,2), SUM(x.price_at_booking)) AS total_price
FROM Appointments a
JOIN Clients c ON c.client_id = a.client_id
JOIN Masters m ON m.master_id = a.master_id
JOIN AppointmentServices x ON x.appointment_id = a.appointment_id
JOIN Services s ON s.service_id = x.service_id
GROUP BY a.appointment_id, a.client_id, a.master_id, a.appointment_date, a.start_time, a.end_time,
         a.status, c.first_name, c.last_name, m.first_name, m.last_name;
GO

CREATE OR ALTER VIEW dbo.v_invoice_totals AS
SELECT i.invoice_id, i.invoice_number, i.issued_at, i.appointment_id, a.client_id, a.total_price,
       COALESCE(p.paid, 0) AS paid_amount, a.total_price - COALESCE(p.paid, 0) AS balance
FROM Invoices i
JOIN dbo.v_appointment_details a ON a.appointment_id = i.appointment_id
LEFT JOIN (
    SELECT invoice_id, CONVERT(decimal(28,2), SUM(amount)) AS paid
    FROM Payments WHERE status = 'COMPLETED' GROUP BY invoice_id
) p ON p.invoice_id = i.invoice_id;
GO

CREATE OR ALTER VIEW dbo.v_daily_finance AS
SELECT [day], SUM(revenue) AS revenue, SUM(expenses) AS expenses, SUM(revenue - expenses) AS profit
FROM (
    SELECT CONVERT(date, SWITCHOFFSET(payment_date, '+03:00')) AS [day],
           amount AS revenue, CONVERT(decimal(12,2), 0) AS expenses
    FROM Payments WHERE status = 'COMPLETED'
    UNION ALL
    SELECT expense_date, 0, amount FROM Expenses
) entries GROUP BY [day];
GO

CREATE OR ALTER TRIGGER dbo.appointment_change_guard ON Appointments
AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;

    IF COALESCE(TRY_CONVERT(int, SESSION_CONTEXT(N'beautyspace_create_booking')), 0) <> 1
       AND EXISTS (
           SELECT 1 FROM inserted i LEFT JOIN deleted d ON d.appointment_id = i.appointment_id
           WHERE d.appointment_id IS NULL
       )
        THROW 51000, N'Создавайте запись с услугами через процедуру create_appointment.', 1;

    IF EXISTS (
        SELECT 1 FROM inserted i JOIN deleted d ON d.appointment_id = i.appointment_id
        WHERE i.client_id <> d.client_id OR i.master_id <> d.master_id
           OR i.appointment_date <> d.appointment_date OR i.start_time <> d.start_time OR i.end_time <> d.end_time
    )
        THROW 51000, N'Реквизиты записи фиксируются при её создании.', 1;

    IF EXISTS (
        SELECT 1 FROM inserted i LEFT JOIN deleted d ON d.appointment_id = i.appointment_id
        WHERE (d.appointment_id IS NULL AND i.status <> 'NEW')
           OR (d.status <> i.status AND NOT (
                (d.status = 'NEW' AND i.status IN ('CONFIRMED', 'CANCELLED')) OR
                (d.status = 'CONFIRMED' AND i.status IN ('IN_PROGRESS', 'CANCELLED', 'NO_SHOW')) OR
                (d.status = 'IN_PROGRESS' AND i.status = 'COMPLETED')
           ))
    )
        THROW 51000, N'Недопустимый статус записи.', 1;

    IF EXISTS (
        SELECT 1 FROM inserted i LEFT JOIN deleted d ON d.appointment_id = i.appointment_id
        WHERE d.appointment_id IS NULL AND NOT EXISTS (
            SELECT 1 FROM Schedules s WITH (UPDLOCK, HOLDLOCK)
            WHERE s.master_id = i.master_id AND s.work_date = i.appointment_date
              AND s.start_time <= i.start_time AND s.end_time >= i.end_time
        )
    )
        THROW 51000, N'Запись выходит за пределы смены мастера.', 1;

    IF EXISTS (
        SELECT 1 FROM inserted i LEFT JOIN deleted d ON d.appointment_id = i.appointment_id
        JOIN Appointments a WITH (UPDLOCK, HOLDLOCK)
          ON a.master_id = i.master_id AND a.appointment_date = i.appointment_date
         AND a.appointment_id <> i.appointment_id AND a.start_time < i.end_time AND i.start_time < a.end_time
        WHERE d.appointment_id IS NULL AND a.status NOT IN ('CANCELLED', 'NO_SHOW')
    )
        THROW 51001, N'Это время уже занято.', 1;

    INSERT INTO AppointmentStatusHistory (appointment_id, previous_status, new_status)
    SELECT i.appointment_id, d.status, i.status
    FROM inserted i LEFT JOIN deleted d ON d.appointment_id = i.appointment_id
    WHERE d.appointment_id IS NULL OR d.status <> i.status;
END;
GO

CREATE OR ALTER TRIGGER dbo.schedule_overlap_guard ON Schedules
AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1 FROM inserted i
        JOIN Schedules s WITH (UPDLOCK, HOLDLOCK)
          ON s.master_id = i.master_id AND s.work_date = i.work_date AND s.schedule_id <> i.schedule_id
         AND s.start_time < i.end_time AND i.start_time < s.end_time
    )
        THROW 51001, N'Смены мастера пересекаются.', 1;

    IF EXISTS (
        SELECT 1 FROM deleted d JOIN Appointments a WITH (UPDLOCK, HOLDLOCK)
          ON a.master_id = d.master_id AND a.appointment_date = d.work_date
        WHERE a.status IN ('NEW', 'CONFIRMED', 'IN_PROGRESS') AND NOT EXISTS (
            SELECT 1 FROM Schedules s
            WHERE s.master_id = a.master_id AND s.work_date = a.appointment_date
              AND s.start_time <= a.start_time AND s.end_time >= a.end_time
        )
    )
        THROW 51000, N'Изменение смены оставляет запись без рабочего времени.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.appointment_service_guard ON AppointmentServices
AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1 FROM Appointments a WITH (UPDLOCK, HOLDLOCK)
        JOIN (SELECT appointment_id FROM inserted UNION SELECT appointment_id FROM deleted) x
          ON x.appointment_id = a.appointment_id
        WHERE a.status NOT IN ('NEW', 'CONFIRMED')
    )
        THROW 51000, N'Состав записи зафиксирован.', 1;
    IF EXISTS (
        SELECT 1 FROM inserted i JOIN Appointments a ON a.appointment_id = i.appointment_id
        WHERE NOT EXISTS (
            SELECT 1 FROM MasterServices ms WHERE ms.master_id = a.master_id AND ms.service_id = i.service_id
        )
    )
        THROW 51000, N'Мастер не выполняет эту услугу.', 1;
    IF EXISTS (
        SELECT 1 FROM deleted d WHERE NOT EXISTS (
            SELECT 1 FROM AppointmentServices x WHERE x.appointment_id = d.appointment_id
        )
    )
        THROW 51000, N'Запись должна содержать хотя бы одну услугу.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.invoice_completed_appointment ON Invoices
AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1 FROM inserted i
        JOIN Appointments a WITH (UPDLOCK, HOLDLOCK) ON a.appointment_id = i.appointment_id
        WHERE a.status <> 'COMPLETED'
    ) OR EXISTS (
        SELECT 1 FROM inserted i JOIN deleted d ON d.invoice_id = i.invoice_id
        WHERE i.appointment_id <> d.appointment_id
    )
        THROW 51000, N'Счёт выставляется по завершённой записи и сохраняет связь с ней.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.payment_balance_guard ON Payments
AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted WHERE status = 'COMPLETED')
        THROW 51000, N'Проведённый платёж зафиксирован.', 1;

    DECLARE @locked_invoice int;
    SELECT @locked_invoice = v.invoice_id
    FROM Invoices v WITH (UPDLOCK, HOLDLOCK)
    JOIN (SELECT DISTINCT invoice_id FROM inserted WHERE status = 'COMPLETED') i ON i.invoice_id = v.invoice_id;

    IF EXISTS (
        SELECT 1 FROM inserted i JOIN dbo.v_invoice_totals v ON v.invoice_id = i.invoice_id
        WHERE i.status = 'COMPLETED' AND v.balance < 0
    )
        THROW 51000, N'Сумма превышает остаток по счёту.', 1;
END;
GO

CREATE OR ALTER PROCEDURE dbo.create_appointment
    @client_id int, @master_id int, @appointment_date date, @start_time time(0),
    @service_ids nvarchar(max), @id int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF ISJSON(@service_ids) <> 1 OR LEFT(LTRIM(@service_ids), 1) <> N'['
        THROW 51000, N'Укажите список услуг.', 1;

    DECLARE @requested table (service_id int);
    INSERT INTO @requested SELECT TRY_CONVERT(int, [value]) FROM OPENJSON(@service_ids);
    IF NOT EXISTS (SELECT 1 FROM @requested) OR EXISTS (
        SELECT 1 FROM @requested GROUP BY service_id HAVING service_id IS NULL OR COUNT(*) > 1
    )
        THROW 51000, N'Укажите уникальные идентификаторы услуг.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @lock_result int, @lock_name nvarchar(255) =
            CONCAT(N'booking:', @master_id, N':', CONVERT(char(10), @appointment_date, 23));
        EXEC @lock_result = sys.sp_getapplock @Resource = @lock_name, @LockMode = 'Exclusive',
            @LockOwner = 'Transaction', @LockTimeout = 5000;
        IF @lock_result < 0 THROW 51002, N'Расписание занято другой операцией.', 1;

        IF NOT EXISTS (SELECT 1 FROM Masters WITH (HOLDLOCK) WHERE master_id = @master_id AND status = 'ACTIVE')
            THROW 51000, N'Мастер недоступен.', 1;
        DECLARE @items table (service_id int PRIMARY KEY, price decimal(12,2), duration_minutes int);
        INSERT INTO @items
        SELECT s.service_id, s.price, s.duration_minutes
        FROM Services s WITH (HOLDLOCK)
        JOIN MasterServices ms WITH (HOLDLOCK) ON ms.service_id = s.service_id AND ms.master_id = @master_id
        JOIN @requested r ON r.service_id = s.service_id
        WHERE s.status = 'ACTIVE';
        IF (SELECT COUNT(*) FROM @items) <> (SELECT COUNT(*) FROM @requested)
            THROW 51000, N'Мастер не выполняет одну из выбранных услуг.', 1;

        DECLARE @start_seconds int = DATEDIFF(second, CAST('00:00:00' AS time), @start_time);
        DECLARE @duration bigint = (SELECT SUM(CONVERT(bigint, duration_minutes)) FROM @items);
        IF @start_seconds + 60 * @duration >= 86400
            THROW 51000, N'Запись должна завершаться в тот же день.', 1;
        DECLARE @end_time time(0) = CONVERT(time(0), DATEADD(second, @start_seconds + CONVERT(int, 60 * @duration), CAST(@appointment_date AS datetime2)));

        EXEC sys.sp_set_session_context @key = N'beautyspace_create_booking', @value = 1;
        INSERT INTO Appointments (client_id, master_id, appointment_date, start_time, end_time)
        VALUES (@client_id, @master_id, @appointment_date, @start_time, @end_time);
        SET @id = CONVERT(int, SCOPE_IDENTITY());
        EXEC sys.sp_set_session_context @key = N'beautyspace_create_booking', @value = NULL;
        INSERT INTO AppointmentServices (appointment_id, service_id, price_at_booking)
        SELECT @id, service_id, price FROM @items;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        EXEC sys.sp_set_session_context @key = N'beautyspace_create_booking', @value = NULL;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.issue_invoice @appointment_id int, @id int OUTPUT AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO Invoices (appointment_id, invoice_number)
    VALUES (@appointment_id, CONCAT(N'BS-', @appointment_id));
    SET @id = CONVERT(int, SCOPE_IDENTITY());
END;
GO

CREATE OR ALTER PROCEDURE dbo.register_payment
    @invoice_id int, @amount decimal(12,2), @method varchar(20), @actor int AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @locked int;
        SELECT @locked = invoice_id FROM Invoices WITH (UPDLOCK, HOLDLOCK) WHERE invoice_id = @invoice_id;
        IF @locked IS NULL THROW 51000, N'Счёт не найден.', 1;
        INSERT INTO Payments (invoice_id, amount, payment_method, status)
        VALUES (@invoice_id, @amount, @method, 'COMPLETED');
        INSERT INTO AuditLogs (user_id, entity_name, entity_id, action_type)
        VALUES (@actor, N'payments', CONVERT(int, SCOPE_IDENTITY()), 'CREATED');
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

COMMIT TRANSACTION;
GO
