SET XACT_ABORT ON;
BEGIN TRANSACTION;
GO
CREATE OR ALTER FUNCTION dbo.fn_booking_total(@appointment_id int)
RETURNS decimal(28,2)
AS
BEGIN
    RETURN COALESCE((SELECT SUM(CONVERT(decimal(28,2),price_at_booking))
                    FROM AppointmentServices WHERE appointment_id=@appointment_id),0);
END;
GO
CREATE OR ALTER FUNCTION dbo.fn_invoice_balance(@invoice_id int)
RETURNS decimal(28,2)
AS
BEGIN
    DECLARE @total decimal(28,2) = (
        SELECT dbo.fn_booking_total(appointment_id) FROM Invoices WHERE invoice_id=@invoice_id);
    RETURN @total - COALESCE((SELECT SUM(CONVERT(decimal(28,2),amount)) FROM Payments
                             WHERE invoice_id=@invoice_id AND status='COMPLETED'),0);
END;
GO
CREATE OR ALTER FUNCTION dbo.fn_finance_period(@date_from date, @date_to date)
RETURNS TABLE
AS RETURN (
    SELECT [day],revenue,expenses,profit FROM dbo.v_daily_finance WHERE [day] BETWEEN @date_from AND @date_to
);
GO
INSERT INTO admin.RolePermissions (role_id,permission_code,enabled)
SELECT r.role_id,p.permission_code,1 FROM Roles r JOIN (VALUES
    ('MASTER','SCHEDULE_READ'),('MANAGER','SCHEDULE_READ'),('MANAGER','SCHEDULE_WRITE')
) p(role_code,permission_code) ON p.role_code=r.role_code
WHERE NOT EXISTS (SELECT 1 FROM admin.RolePermissions x WHERE x.role_id=r.role_id AND x.permission_code=p.permission_code);
COMMIT TRANSACTION;
GO
