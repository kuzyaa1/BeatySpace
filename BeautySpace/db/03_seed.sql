SET XACT_ABORT ON;
BEGIN TRANSACTION;
DECLARE @today date = CONVERT(date, SWITCHOFFSET(SYSDATETIMEOFFSET(), '+03:00'));

INSERT INTO Roles (role_code, role_name) VALUES
('CLIENT', N'Клиент'), ('MASTER', N'Мастер'), ('MANAGER', N'Управляющий'),
('DIRECTOR', N'Директор'), ('ADMIN', N'Администратор БД');

-- ASP.NET Core Identity V3 hashes. Each demo account has its own password, listed in README.txt and README-technical.md.
INSERT INTO Users (role_id, login, password_hash, email)
SELECT r.role_id, fixture.login, fixture.password_hash, CONCAT(fixture.login, N'@example.test')
FROM (VALUES
    (N'client', 'CLIENT', N'AQAAAAIAAYagAAAAEPWuGfrDbql0HACRkk7br2hxsxzySxtbiw+rIQAz1c1M+nF2xj3TbKHcPzNlGOna2A=='),
    (N'client2', 'CLIENT', N'AQAAAAIAAYagAAAAEHn9wGxZ2N8KdT4yMU2xa927HHf4NhF80d8HG1q+XMSIX8p7QIzy2ealzGTLCngQQQ=='),
    (N'master', 'MASTER', N'AQAAAAIAAYagAAAAEKt1+ZjvnVh+hh1dNKsrnrHNuWgrGbEzqr/dxChZCBFf+5999zy/z4mi0z/9/cHipw=='),
    (N'master2', 'MASTER', N'AQAAAAIAAYagAAAAECAcoLjiEC0QPOKrR5ZjRiFKN2yyeaTfgqZRqskn+IqDu2YDwuCcu40cOucICGK5fg=='),
    (N'manager', 'MANAGER', N'AQAAAAIAAYagAAAAEIPgqWmd1GWgXOgS9HBdWoUv/sYqRljBrNeG6qlohsLijRB+V5mIzhnyDSnkPbIxag=='),
    (N'director', 'DIRECTOR', N'AQAAAAIAAYagAAAAEFCN7pBUE4TqLLFWtMWaCAbTHxoTsHn8CmGkNzh7/EMYQVrQtenODejkp94Cv9HnLg=='),
    (N'admin', 'ADMIN', N'AQAAAAIAAYagAAAAEKwCFrBjEFtr9ghklMSa4AqSWqpxXeUmyZp17t1OEgiH3fcw3Fk4iLGOy+a575E7Ww==')
) fixture(login, role_code, password_hash)
JOIN Roles r ON r.role_code = fixture.role_code;

INSERT INTO Clients (user_id, first_name, last_name, phone)
SELECT u.user_id, n.first_name, n.last_name, n.phone
FROM Users u
JOIN (VALUES (N'client', N'Анна', N'Волкова', N'+70000000001'),
             (N'client2', N'Мария', N'Орлова', N'+70000000002'))
    n(login, first_name, last_name, phone) ON n.login = u.login;

INSERT INTO Masters (user_id, first_name, last_name, specialization, phone)
SELECT u.user_id, n.first_name, n.last_name, n.specialization, n.phone
FROM Users u
JOIN (VALUES (N'master', N'Елена', N'Соколова', N'Стилист', N'+70000000003'),
             (N'master2', N'Ирина', N'Лебедева', N'Ногтевой сервис', N'+70000000004'))
    n(login, first_name, last_name, specialization, phone) ON n.login = u.login;

INSERT INTO ServiceCategories (category_name, description) VALUES
(N'Волосы', N'Стрижка и укладка'), (N'Ногти', N'Маникюр и уход');

INSERT INTO Services (category_id, service_name, description, price, duration_minutes)
SELECT c.category_id, s.service_name, s.description, s.price, s.duration
FROM ServiceCategories c
JOIN (VALUES
    (N'Волосы', N'Стрижка', N'Подбор формы и стрижка', 1500, 45),
    (N'Волосы', N'Укладка', N'Укладка после стрижки', 1200, 30),
    (N'Ногти', N'Маникюр', N'Обработка ногтей и уход', 1800, 60)
) s(category_name, service_name, description, price, duration) ON s.category_name = c.category_name;

INSERT INTO MasterServices (master_id, service_id)
SELECT m.master_id, s.service_id
FROM Masters m JOIN Users u ON u.user_id = m.user_id
CROSS JOIN Services s JOIN ServiceCategories c ON c.category_id = s.category_id
WHERE (u.login = N'master' AND c.category_name = N'Волосы')
   OR (u.login = N'master2' AND c.category_name = N'Ногти');

INSERT INTO Schedules (master_id, work_date, start_time, end_time)
SELECT m.master_id, DATEADD(day, d.offset_days, @today), '09:00', '18:00'
FROM Masters m
CROSS JOIN (VALUES (-1),(0),(1),(2),(3),(4),(5),(6),(7),(8),(9),(10),(11),(12),(13),(14)) d(offset_days);

DECLARE @client int = (SELECT c.client_id FROM Clients c JOIN Users u ON u.user_id = c.user_id WHERE u.login = N'client');
DECLARE @master int = (SELECT m.master_id FROM Masters m JOIN Users u ON u.user_id = m.user_id WHERE u.login = N'master');
DECLARE @services nvarchar(max) = (SELECT CONCAT(N'[', STRING_AGG(CONVERT(nvarchar(max), service_id), N','), N']')
    FROM MasterServices WHERE master_id = @master);
DECLARE @yesterday date = DATEADD(day, -1, @today), @tomorrow date = DATEADD(day, 1, @today);
DECLARE @booking_id int, @invoice_id int;

EXEC dbo.create_appointment @client, @master, @yesterday, '10:00', @services, @booking_id OUTPUT;
UPDATE Appointments SET status = 'CONFIRMED' WHERE appointment_id = @booking_id;
UPDATE Appointments SET status = 'IN_PROGRESS' WHERE appointment_id = @booking_id;
UPDATE Appointments SET status = 'COMPLETED' WHERE appointment_id = @booking_id;
EXEC dbo.issue_invoice @booking_id, @invoice_id OUTPUT;
INSERT INTO Payments (invoice_id, amount, payment_method, status)
VALUES (@invoice_id, 1200, 'CARD', 'COMPLETED'), (@invoice_id, 900, 'CASH', 'COMPLETED');
EXEC dbo.create_appointment @client, @master, @tomorrow, '11:00', @services, @booking_id OUTPUT;

INSERT INTO Expenses (recorded_by_user_id, expense_date, amount, category, description)
SELECT user_id, @today, 450, N'Материалы', N'Расходные материалы'
FROM Users WHERE login = N'manager';

COMMIT TRANSACTION;
