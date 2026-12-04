SET XACT_ABORT ON;
BEGIN TRANSACTION;
-- Upgrade known course credentials once. Preserve later password changes.
DECLARE @changed TABLE (user_id int);
UPDATE u SET password_hash=p.new_hash, session_version=u.session_version+1
OUTPUT inserted.user_id INTO @changed
FROM Users u JOIN (VALUES
    (N'client',N'AQAAAAIAAYagAAAAEGP18nKIiOHC/RTirBAObKieMzNE9Kym+KbIDt8SI4kPBABItx5o/USJaOfOwSLSDg==',N'AQAAAAIAAYagAAAAEPWuGfrDbql0HACRkk7br2hxsxzySxtbiw+rIQAz1c1M+nF2xj3TbKHcPzNlGOna2A=='),
    (N'client2',N'AQAAAAIAAYagAAAAEBSICQCHYJvnCo82aY7G9NavFEhadpQ94WCYJQu9mVacOmvw9PokPKnBxWMYU3mMyg==',N'AQAAAAIAAYagAAAAEHn9wGxZ2N8KdT4yMU2xa927HHf4NhF80d8HG1q+XMSIX8p7QIzy2ealzGTLCngQQQ=='),
    (N'master',N'AQAAAAIAAYagAAAAEEQ5YvPtsfOmcrZPLX+taRY1Cie7MObNO/YQW1e6wlFRsnhIAfQEUhjdMvJ5Z5m6yg==',N'AQAAAAIAAYagAAAAEKt1+ZjvnVh+hh1dNKsrnrHNuWgrGbEzqr/dxChZCBFf+5999zy/z4mi0z/9/cHipw=='),
    (N'master2',N'AQAAAAIAAYagAAAAEMcgf7ADsAAPFK5mvLs5NNJk5Y7ErqYtL0utUZc5A3jAeWREgR9JIW04bwnC9MjBAw==',N'AQAAAAIAAYagAAAAECAcoLjiEC0QPOKrR5ZjRiFKN2yyeaTfgqZRqskn+IqDu2YDwuCcu40cOucICGK5fg=='),
    (N'manager',N'AQAAAAIAAYagAAAAEMGCVuSQtNuz0/ogJKbIMCNGNMud7AlsHjwO70Q9x48OMkxKRMk6nw1MzoNJlHqblA==',N'AQAAAAIAAYagAAAAEIPgqWmd1GWgXOgS9HBdWoUv/sYqRljBrNeG6qlohsLijRB+V5mIzhnyDSnkPbIxag=='),
    (N'director',N'AQAAAAIAAYagAAAAEHpLs0U10e/oH17gpO444DPi7Cvw8qT/Qs0phHTp89bUfplL1B5V+4yqOlaq6MXNNQ==',N'AQAAAAIAAYagAAAAEFCN7pBUE4TqLLFWtMWaCAbTHxoTsHn8CmGkNzh7/EMYQVrQtenODejkp94Cv9HnLg=='),
    (N'admin',N'AQAAAAIAAYagAAAAEK0NG3ze0G4T7ur+FbUwa4js3S5XZSBXD927lVuJxCxbGgux8/YOiw9yrqgjBH2U3A==',N'AQAAAAIAAYagAAAAEKwCFrBjEFtr9ghklMSa4AqSWqpxXeUmyZp17t1OEgiH3fcw3Fk4iLGOy+a575E7Ww==')
) p(login,old_hash,new_hash) ON p.login=u.login AND p.old_hash=u.password_hash;
INSERT INTO AuditLogs (user_id,entity_name,entity_id,action_type)
SELECT NULL,N'users',user_id,'DEMO_PASSWORD_ROTATED' FROM @changed;
UPDATE Roles SET role_name=N'Администратор БД'
WHERE role_code='ADMIN' AND role_name<>N'Администратор БД';
COMMIT TRANSACTION;
