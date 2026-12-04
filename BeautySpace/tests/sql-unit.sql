SET NOCOUNT ON;
SET XACT_ABORT ON;
IF (SELECT COUNT(*) FROM sys.procedures WHERE schema_id=SCHEMA_ID(N'dbo'))<3 THROW 52000,'Expected three procedures.',1;
IF (SELECT COUNT(*) FROM sys.objects WHERE schema_id=SCHEMA_ID(N'dbo') AND type IN ('FN','IF','TF'))<3 THROW 52000,'Expected three functions.',1;
IF (SELECT COUNT(*) FROM sys.triggers WHERE is_ms_shipped=0)<3 THROW 52000,'Expected three triggers.',1;
PRINT 'PASS SQL object counts';
DECLARE @appointment int=(SELECT MIN(appointment_id) FROM Invoices);
IF dbo.fn_booking_total(@appointment)<>(SELECT SUM(price_at_booking) FROM AppointmentServices WHERE appointment_id=@appointment)
    THROW 52000,'Booking total is wrong.',1;
IF dbo.fn_booking_total(-1)<>0 THROW 52000,'Missing booking total must be zero.',1;
PRINT 'PASS booking total function';
DECLARE @invoice int=(SELECT MIN(invoice_id) FROM Invoices);
IF dbo.fn_invoice_balance(@invoice)<>(SELECT balance FROM dbo.v_invoice_totals WHERE invoice_id=@invoice)
    THROW 52000,'Invoice balance is wrong.',1;
IF dbo.fn_invoice_balance(-1) IS NOT NULL THROW 52000,'Missing invoice must return NULL.',1;
PRINT 'PASS invoice balance function';
IF EXISTS(SELECT * FROM dbo.fn_finance_period('20000101','20991231') EXCEPT SELECT * FROM dbo.v_daily_finance)
 OR EXISTS(SELECT * FROM dbo.v_daily_finance EXCEPT SELECT * FROM dbo.fn_finance_period('20000101','20991231'))
    THROW 52000,'Finance function differs from its source.',1;
PRINT 'PASS finance period function';
BEGIN TRY
    BEGIN TRANSACTION;
    INSERT INTO Payments(invoice_id,amount,payment_method,status) VALUES (@invoice,0,'CARD','PENDING');
    ROLLBACK;
    THROW 52000,'Zero payment was accepted.',1;
END TRY BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK;
    IF ERROR_NUMBER()<>547 THROW;
END CATCH;
PRINT 'PASS check constraint';
BEGIN TRY
    BEGIN TRANSACTION;
    INSERT INTO Payments(invoice_id,amount,payment_method,status) VALUES (-99999,1,'CARD','PENDING');
    ROLLBACK;
    THROW 52000,'Invalid invoice FK was accepted.',1;
END TRY BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK;
    IF ERROR_NUMBER()<>547 THROW;
END CATCH;
PRINT 'PASS foreign key constraint';
DECLARE @before int=(SELECT COUNT(*) FROM Payments),@amount decimal(12,2)=CONVERT(decimal(12,2),dbo.fn_invoice_balance(@invoice)+1);
BEGIN TRY
    EXEC dbo.register_payment @invoice,@amount,'CARD',NULL;
    THROW 52000,'Overpayment was accepted.',1;
END TRY BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK;
    IF ERROR_NUMBER()<>51000 THROW;
END CATCH;
IF (SELECT COUNT(*) FROM Payments)<>@before THROW 52000,'Failed operation left a payment behind.',1;
PRINT 'PASS payment rollback';
BEGIN TRY
    BEGIN TRANSACTION;
    INSERT INTO Schedules(master_id,work_date,start_time,end_time)
    SELECT TOP(1) master_id,work_date,start_time,end_time FROM Schedules ORDER BY schedule_id;
    ROLLBACK;
    THROW 52000,'Overlapping schedule was accepted.',1;
END TRY BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK;
    IF ERROR_NUMBER()<>51001 THROW;
END CATCH;
PRINT 'PASS schedule overlap trigger';
IF (SELECT COUNT(*) FROM AppointmentStatusHistory WHERE appointment_id=@appointment)<>4
    THROW 52000,'Status history is incomplete.',1;
PRINT 'PASS status history trigger';
PRINT 'SQL unit tests: 9/9 passed.';
