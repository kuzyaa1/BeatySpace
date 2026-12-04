using BeautySpace.Analytics;
using BeautySpace.Contracts;

var date = new DateOnly(2026, 1, 1);
var tests = new Dictionary<string, Action>
{
    ["Money accepts one kopek and maximum"] = () => Check(InputRules.Money(.01m) && InputRules.Money(9999999999.99m)),
    ["Money rejects negative, zero and overflow"] = () => Check(!InputRules.Money(-1) && !InputRules.Money(0) && !InputRules.Money(10000000000m)),
    ["Money rejects fractions of a kopek"] = () => Check(!InputRules.Money(10.001m)),
    ["Period accepts same day and boundary"] = () => Check(InputRules.Period(date, date) && InputRules.Period(date, date.AddDays(366))),
    ["Period rejects reverse and excessive range"] = () => Check(!InputRules.Period(date, date.AddDays(-1)) && !InputRules.Period(date, date.AddDays(367))),
    ["Period rejects missing date"] = () => Check(!InputRules.Period(default, date)),
    ["Empty analytics has zero indicators"] = () =>
    {
        var result = ReportCalculator.Calculate(new(date, date, [], [], [], 0, 0));
        Check(result.Revenue == 0 && result.Profit == 0 && result.CompletionRate == 0 && result.AveragePayment == 0 && result.Days.Count == 1);
    },
    ["Analytics computes totals and negative profit"] = () =>
    {
        var result = ReportCalculator.Calculate(new(date, date, [new(date, 100, 120, -20)], [], [], 2, 30));
        Check(result.Revenue == 100 && result.Expenses == 120 && result.Profit == -20 && result.AveragePayment == 50 && result.Outstanding == 30);
    },
    ["Analytics rounds completion rate and payment"] = () =>
    {
        var result = ReportCalculator.Calculate(new(date, date, [new(date, 100, 0, 100)], [new(date, 3, 1, 1)], [], 3, 0));
        Check(result.CompletionRate == 33.3m && result.AveragePayment == 33.33m && result.Cancelled == 1);
    },
    ["Analytics sorts services and dates"] = () =>
    {
        var result = ReportCalculator.Calculate(new(date, date.AddDays(1),
            [new(date.AddDays(1), 10, 0, 10), new(date, 1, 0, 1)], [],
            [new(1, "Second", 1, 10), new(2, "First", 2, 20)], 1, 0));
        Check(result.Services[0].Name == "First" && result.Days[0].Day == date);
    }
};
var failed = 0;
foreach (var (name, run) in tests)
{
    try { run(); Console.WriteLine($"PASS {name}"); }
    catch (Exception error) { failed++; Console.Error.WriteLine($"FAIL {name}: {error.Message}"); }
}
Console.WriteLine($"Unit tests: {tests.Count - failed}/{tests.Count} passed.");
return failed == 0 ? 0 : 1;

static void Check(bool condition)
{
    if (!condition) throw new InvalidOperationException("Assertion failed.");
}
