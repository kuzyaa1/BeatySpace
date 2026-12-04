namespace BeautySpace.Contracts;

public sealed record FinanceDay(DateOnly Day, decimal Revenue, decimal Expenses, decimal Profit);
public sealed record VisitDay(DateOnly Day, int Total, int Completed, int Cancelled);
public sealed record ServiceMetric(int Id, string Name, int Visits, decimal Amount);
public sealed record AnalyticsSnapshot(DateOnly From, DateOnly To, List<FinanceDay> Days,
    List<VisitDay> Visits, List<ServiceMetric> Services, int Payments, decimal Outstanding);
public sealed record AnalyticsReport(DateOnly From, DateOnly To, List<FinanceDay> Days,
    List<VisitDay> Visits, List<ServiceMetric> Services, decimal Revenue, decimal Expenses,
    decimal Profit, int Bookings, int Completed, int Cancelled, decimal AveragePayment,
    decimal CompletionRate, decimal Outstanding);
