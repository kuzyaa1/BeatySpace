SET NOCOUNT ON;

IF (SELECT COUNT(*) FROM sys.tables WHERE schema_id = SCHEMA_ID(N'dbo')) <> 15
    THROW 51999, N'Должно быть 15 предметных таблиц.', 1;
IF (SELECT COUNT(*) FROM Roles) <> 5
    THROW 51999, N'Должно быть пять ролей.', 1;

DECLARE @invoice_id int, @completed int;
SELECT @invoice_id = invoice_id, @completed = appointment_id
FROM dbo.v_invoice_totals WHERE total_price = 2700 AND paid_amount = 2100 AND balance = 600;
IF @invoice_id IS NULL OR (SELECT SUM(profit) FROM dbo.v_daily_finance) <> 1650
    THROW 51999, N'Суммы демонстрационного счёта и отчёта расходятся.', 1;
IF (SELECT COUNT(*) FROM AppointmentStatusHistory WHERE appointment_id = @completed) <> 4
    THROW 51999, N'История статусов неполная.', 1;

DECLARE @appointment_id int, @client_id int, @master_id int, @date date, @start time(0), @id int;
SELECT @appointment_id = appointment_id, @client_id = client_id, @master_id = master_id,
       @date = appointment_date, @start = start_time FROM Appointments WHERE status = 'NEW';
DECLARE @services nvarchar(max) = (SELECT CONCAT(N'[', STRING_AGG(CONVERT(nvarchar(max), service_id), N','), N']')
    FROM AppointmentServices WHERE appointment_id = @appointment_id);
DECLARE @wrong_service nvarchar(max) = (SELECT CONCAT(N'[',service_id,N']') FROM Services WHERE service_name = N'Маникюр');
DECLARE @manager int = (SELECT user_id FROM Users WHERE login = N'manager');

BEGIN TRY
    INSERT INTO Appointments (client_id, master_id, appointment_date, start_time, end_time)
    VALUES (@client_id, @master_id, @date, '15:00', '15:30');
    THROW 51999, N'Принята запись без состава.', 1;
END TRY BEGIN CATCH
    IF ERROR_NUMBER() <> 51000 THROW;
END CATCH;

BEGIN TRY
    EXEC dbo.create_appointment @client_id, @master_id, @date, @start, @services, @id OUTPUT;
    THROW 51999, N'Пересечение принято.', 1;
END TRY BEGIN CATCH
    IF ERROR_NUMBER() <> 51001 THROW;
END CATCH;

BEGIN TRY
    EXEC dbo.create_appointment @client_id, @master_id, @date, '08:00', @services, @id OUTPUT;
    THROW 51999, N'Запись вне смены принята.', 1;
END TRY BEGIN CATCH
    IF ERROR_NUMBER() <> 51000 THROW;
END CATCH;

BEGIN TRY
    EXEC dbo.create_appointment @client_id, @master_id, @date, '15:00', @wrong_service, @id OUTPUT;
    THROW 51999, N'Чужая услуга принята.', 1;
END TRY BEGIN CATCH
    IF ERROR_NUMBER() <> 51000 THROW;
END CATCH;

BEGIN TRY
    EXEC dbo.issue_invoice @appointment_id, @id OUTPUT;
    THROW 51999, N'Выставлен счёт по незавершённой записи.', 1;
END TRY BEGIN CATCH
    IF ERROR_NUMBER() <> 51000 THROW;
END CATCH;

BEGIN TRY
    EXEC dbo.issue_invoice @completed, @id OUTPUT;
    THROW 51999, N'Выставлен повторный счёт.', 1;
END TRY BEGIN CATCH
    IF ERROR_NUMBER() NOT IN (2601, 2627) THROW;
END CATCH;

BEGIN TRY
    EXEC dbo.register_payment @invoice_id, 601, 'CARD', @manager;
    THROW 51999, N'Переплата принята.', 1;
END TRY BEGIN CATCH
    IF ERROR_NUMBER() <> 51000 THROW;
END CATCH;

BEGIN TRY
    UPDATE Appointments SET status = 'COMPLETED' WHERE appointment_id = @appointment_id;
    THROW 51999, N'Принят неверный переход статуса.', 1;
END TRY BEGIN CATCH
    IF ERROR_NUMBER() <> 51000 THROW;
END CATCH;

BEGIN TRANSACTION;
EXEC dbo.register_payment @invoice_id, 0.01, 'CARD', @manager;
IF NOT EXISTS (SELECT 1 FROM dbo.v_invoice_totals WHERE invoice_id = @invoice_id AND balance = 599.99)
    THROW 51999, N'Остаток потерял точность до копейки.', 1;
ROLLBACK TRANSACTION;

PRINT N'Проверки SQL Server пройдены: структура, история, записи, счета, платежи и отчёт.';
