SET XACT_ABORT ON;
BEGIN TRANSACTION;

-- Rotate only the original shared demo credentials. Later password changes are preserved.
DECLARE @changed TABLE (user_id int);
UPDATE u SET password_hash = p.new_hash, session_version = u.session_version + 1
OUTPUT inserted.user_id INTO @changed
FROM Users u JOIN (VALUES
    (N'client', N'AQAAAAIAAYagAAAAEJRqJS/HnTIDy37zvRDSHz4rHz7o+j8SkblTTs6sHax8JxtjPKq/eUlSflHwgQg2GQ==', N'AQAAAAIAAYagAAAAEGP18nKIiOHC/RTirBAObKieMzNE9Kym+KbIDt8SI4kPBABItx5o/USJaOfOwSLSDg=='),
    (N'client2', N'AQAAAAIAAYagAAAAELi/yYdjEWuFwo6rB/531lS8m2pnT8sKsTWgKcK8c36wwr42rWEep2v91cGMzmE4Ig==', N'AQAAAAIAAYagAAAAEBSICQCHYJvnCo82aY7G9NavFEhadpQ94WCYJQu9mVacOmvw9PokPKnBxWMYU3mMyg=='),
    (N'master', N'AQAAAAIAAYagAAAAEFPJv2CJNnEHmiwR5TYvGR/NZyEScdJnkQEN6uVVUpaLbGyIlsPIpQJsfAS92OEtIg==', N'AQAAAAIAAYagAAAAEEQ5YvPtsfOmcrZPLX+taRY1Cie7MObNO/YQW1e6wlFRsnhIAfQEUhjdMvJ5Z5m6yg=='),
    (N'master2', N'AQAAAAIAAYagAAAAELcZ24xRYB+4L2Oc8bZ+UBVn9TVxAUCXhrbKCgHF+j1cNg2ULo/C6tGX5CXuw8+2Dw==', N'AQAAAAIAAYagAAAAEMcgf7ADsAAPFK5mvLs5NNJk5Y7ErqYtL0utUZc5A3jAeWREgR9JIW04bwnC9MjBAw=='),
    (N'manager', N'AQAAAAIAAYagAAAAEN+CL/QXTL2EXsWhudPJGxWd4fD2Kf7vqBYGMQ60EEWlte3rCrVRGNhArfkB3SohMw==', N'AQAAAAIAAYagAAAAEMGCVuSQtNuz0/ogJKbIMCNGNMud7AlsHjwO70Q9x48OMkxKRMk6nw1MzoNJlHqblA=='),
    (N'director', N'AQAAAAIAAYagAAAAEN2kOeqRiERKuKyL7UXk1XHQaaGErccVKUtDoDN9UyXysw9ZGut7WoLoVAAXVwv1aw==', N'AQAAAAIAAYagAAAAEHpLs0U10e/oH17gpO444DPi7Cvw8qT/Qs0phHTp89bUfplL1B5V+4yqOlaq6MXNNQ=='),
    (N'admin', N'AQAAAAIAAYagAAAAEJz4hHvMFJtMAZIoBwe7R6FCRfGQP01DMa1C2Ih8qZeadDPZk9Mj25A7N5NcrTXVvQ==', N'AQAAAAIAAYagAAAAEK0NG3ze0G4T7ur+FbUwa4js3S5XZSBXD927lVuJxCxbGgux8/YOiw9yrqgjBH2U3A==')
) p(login, old_hash, new_hash) ON p.login = u.login AND p.old_hash = u.password_hash;

INSERT INTO AuditLogs (user_id, entity_name, entity_id, action_type)
SELECT NULL, N'users', user_id, 'DEMO_PASSWORD_ROTATED' FROM @changed;
COMMIT TRANSACTION;
