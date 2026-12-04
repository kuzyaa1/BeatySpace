#!/usr/bin/env bash
set -euo pipefail
export SQLCMDPASSWORD="${SQL_SA_PASSWORD:?SQL_SA_PASSWORD is required}"
database="${BEAUTYSPACE_DATABASE:-BeautySpace_Docker}"
if [[ ! "$database" =~ ^[A-Za-z][A-Za-z0-9_]{0,62}$ ]]; then
  echo 'Invalid database name.' >&2
  exit 1
fi
# Secrets are passed through environment variables, never echoed or embedded in images.
sqlcmd=(/opt/mssql-tools18/bin/sqlcmd -S sqlserver -U sa -C -b -l 30 -f 65001)
exists="$("${sqlcmd[@]}" -d master -h -1 -W -Q "SET NOCOUNT ON; SELECT IIF(DB_ID(N'$database') IS NULL,0,1);")"
if [[ "${exists//[[:space:]]/}" == "0" ]]; then
  "${sqlcmd[@]}" -d master -Q "CREATE DATABASE [$database];"
  scripts=(01_schema 02_logic 03_seed 04_verify 05_admin 06_account_passwords 07_database_admin 08_reporting)
else
  # An interrupted first creation must not be silently treated as a complete database.
  ready="$("${sqlcmd[@]}" -d "$database" -h -1 -W -Q "SET NOCOUNT ON; SELECT IIF(OBJECT_ID(N'dbo.register_payment',N'P') IS NOT NULL AND OBJECT_ID(N'dbo.v_daily_finance',N'V') IS NOT NULL AND OBJECT_ID(N'dbo.Users',N'U') IS NOT NULL,1,0);")"
  if [[ "${ready//[[:space:]]/}" != "1" ]]; then
    echo 'The existing database is incomplete. No data was replaced. Inspect the initialization logs.' >&2
    exit 1
  fi
  scripts=(09_table_names 02_logic 05_admin 06_account_passwords 07_database_admin 08_reporting)
fi
for script in "${scripts[@]}"; do
  "${sqlcmd[@]}" -d "$database" -i "/bootstrap/db/${script}.sql"
done
export SQLCMDPASSWORD="${SQL_SA_PASSWORD}"
"${sqlcmd[@]}" -d "$database" -v "AppPassword=${SQL_APP_PASSWORD:?SQL_APP_PASSWORD is required}" -i /bootstrap/application-login.sql
echo "Database $database is ready; existing rows and account passwords are preserved."
