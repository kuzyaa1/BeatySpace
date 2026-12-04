SET XACT_ABORT ON;
IF DB_NAME() <> 'BeautySpace_DockerQA_20261204' THROW 52000, 'QA database required', 1;
BEGIN TRANSACTION;
DECLARE @i int=1;
WHILE @i<=100
BEGIN
 DECLARE @login nvarchar(100)=CONCAT('load',RIGHT(CONCAT('000',@i),3));
 IF NOT EXISTS(SELECT 1 FROM Users WHERE login=@login)
 BEGIN
  INSERT INTO Users(role_id,login,password_hash,email,status)
   SELECT role_id,@login,password_hash,email,'ACTIVE' FROM Users WHERE login='client';
  DECLARE @user int=CONVERT(int,SCOPE_IDENTITY());
  INSERT INTO Clients(user_id,first_name,last_name,phone)
   SELECT @user,c.first_name,c.last_name,c.phone FROM Clients c JOIN Users u ON u.user_id=c.user_id WHERE u.login='client';
 END;
 SET @i+=1;
END;
COMMIT;
SELECT DB_NAME() AS DatabaseName,COUNT(*) AS IndependentClientAccounts FROM Users WHERE login LIKE 'load[0-9][0-9][0-9]';
