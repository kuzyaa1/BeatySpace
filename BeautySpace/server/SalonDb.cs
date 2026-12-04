using System.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;

public sealed class SalonDb(DbContextOptions<SalonDb> options) : DbContext(options)
{
    public DbSet<ServiceCategory> Categories => Set<ServiceCategory>();
    public DbSet<SalonService> Services => Set<SalonService>();

    protected override void OnModelCreating(ModelBuilder model)
    {
        model.HasDefaultSchema("dbo");
        var category = model.Entity<ServiceCategory>();
        category.ToTable("ServiceCategories");
        category.HasKey(x => x.Id);
        category.Property(x => x.Id).HasColumnName("category_id").ValueGeneratedOnAdd();
        category.Property(x => x.Name).HasColumnName("category_name");
        category.Property(x => x.Description).HasColumnName("description");

        var service = model.Entity<SalonService>();
        service.ToTable("Services");
        service.HasKey(x => x.Id);
        service.Property(x => x.Id).HasColumnName("service_id").ValueGeneratedOnAdd();
        service.Property(x => x.CategoryId).HasColumnName("category_id");
        service.Property(x => x.Name).HasColumnName("service_name");
        service.Property(x => x.Description).HasColumnName("description");
        service.Property(x => x.Price).HasColumnName("price").HasPrecision(12, 2);
        service.Property(x => x.DurationMinutes).HasColumnName("duration_minutes");
        service.Property(x => x.Status).HasColumnName("status");
    }

    public async Task<int> CallAsync(string sql, CancellationToken cancellationToken, params object[] values)
    {
        var connection = Database.GetDbConnection();
        var openedHere = connection.State != ConnectionState.Open;
        if (openedHere)
            await Database.OpenConnectionAsync(cancellationToken);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = sql;
            command.Transaction = Database.CurrentTransaction?.GetDbTransaction();
            for (var index = 0; index < values.Length; index++)
            {
                var parameter = command.CreateParameter();
                parameter.ParameterName = $"p{index}";
                parameter.Value = values[index];
                command.Parameters.Add(parameter);
            }
            return (int)(await command.ExecuteScalarAsync(cancellationToken)
                ?? throw new InvalidOperationException("Процедура не вернула идентификатор."));
        }
        finally
        {
            if (openedHere)
                await Database.CloseConnectionAsync();
        }
    }
}

public sealed class ServiceCategory
{
    public int Id { get; set; }
    public string Name { get; set; } = "";
    public string? Description { get; set; }
}

public sealed class SalonService
{
    public int Id { get; set; }
    public int CategoryId { get; set; }
    public string Name { get; set; } = "";
    public string? Description { get; set; }
    public decimal Price { get; set; }
    public int DurationMinutes { get; set; }
    public string Status { get; set; } = "ACTIVE";
}
