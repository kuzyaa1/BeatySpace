using BeautySpace.Contracts;

namespace BeautySpace.Analytics;

public static class ReportCalculator
{
    public static AnalyticsReport Calculate(AnalyticsSnapshot data)
    {
        var revenue = data.Days.Sum(day => day.Revenue);
        var expenses = data.Days.Sum(day => day.Expenses);
        var bookings = data.Visits.Sum(day => day.Total);
        var completed = data.Visits.Sum(day => day.Completed);
        var byDate = data.Days.ToDictionary(day => day.Day);
        var timeline = Enumerable.Range(0, data.To.DayNumber - data.From.DayNumber + 1)
            .Select(offset => data.From.AddDays(offset))
            .Select(day => byDate.GetValueOrDefault(day) ?? new FinanceDay(day, 0, 0, 0)).ToList();
        return new(data.From, data.To, timeline,
            data.Visits.OrderBy(day => day.Day).ToList(), data.Services.OrderByDescending(row => row.Visits).ThenBy(row => row.Name).ToList(),
            revenue, expenses, revenue - expenses, bookings, completed, data.Visits.Sum(day => day.Cancelled),
            data.Payments == 0 ? 0 : decimal.Round(revenue / data.Payments, 2),
            bookings == 0 ? 0 : decimal.Round(100m * completed / bookings, 1), data.Outstanding);
    }
}
