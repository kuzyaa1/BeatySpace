public static class InputRules
{
    public static bool Money(decimal amount) => amount is > 0 and <= 9999999999.99m && decimal.Round(amount, 2) == amount;
    public static bool Period(DateOnly from, DateOnly to) => from != default && from <= to && to.DayNumber - from.DayNumber <= 366;
}
