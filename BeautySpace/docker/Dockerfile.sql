FROM mcr.microsoft.com/mssql/server:2022-latest
USER root
RUN mkdir -p /var/opt/mssql/backup && chown 10001:0 /var/opt/mssql/backup && chmod 770 /var/opt/mssql/backup
USER mssql
