SET XACT_ABORT ON;
BEGIN TRANSACTION;
IF SUSER_ID(N'beautyspace_app') IS NULL
    CREATE LOGIN beautyspace_app WITH PASSWORD=N'$(AppPassword)', CHECK_POLICY=ON;
ELSE
    ALTER LOGIN beautyspace_app WITH PASSWORD=N'$(AppPassword)';
-- The administrator panel restores backups into new recovery databases.
-- This login has no server-level permission to create logins or change server roles.
IF IS_SRVROLEMEMBER(N'dbcreator',N'beautyspace_app')<>1
    ALTER SERVER ROLE dbcreator ADD MEMBER beautyspace_app;
IF DATABASE_PRINCIPAL_ID(N'beautyspace_app') IS NULL
    CREATE USER beautyspace_app FOR LOGIN beautyspace_app;
IF IS_ROLEMEMBER(N'db_owner',N'beautyspace_app')<>1
    ALTER ROLE db_owner ADD MEMBER beautyspace_app;
COMMIT TRANSACTION;
