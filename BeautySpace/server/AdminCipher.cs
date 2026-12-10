using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.DataProtection;

sealed class AdminCipher
{
    public const string Prefix = "enc:v1:";
    public const string DefaultAlgorithm = "AES-256-GCM";
    private readonly IDataProtector protector;
    private readonly Lazy<byte[]> masterKey;

    public AdminCipher(IDataProtectionProvider protection, IWebHostEnvironment environment, IConfiguration configuration)
    {
        protector = protection.CreateProtector("BeautySpace.Admin.MasterKey.v1");
        var directory = configuration["Admin:KeyDirectory"]
            ?? Path.GetFullPath(Path.Combine(environment.ContentRootPath, "..", ".local", "security"));
        masterKey = new Lazy<byte[]>(() => LoadKey(directory));
    }

    public static bool IsSupported(string? algorithm) => algorithm is "AES-128-GCM" or "AES-256-GCM";

    public string Seal(string plaintext, string purpose)
    {
        const string algorithm = DefaultAlgorithm;
        var key = DeriveKey(algorithm);
        var data = Encoding.UTF8.GetBytes(plaintext);
        var envelope = new byte[28 + data.Length];
        RandomNumberGenerator.Fill(envelope.AsSpan(0, 12));
        using var cipher = new AesGcm(key, 16);
        cipher.Encrypt(envelope.AsSpan(0, 12), data, envelope.AsSpan(28),
            envelope.AsSpan(12, 16), Encoding.UTF8.GetBytes(purpose));
        return Prefix + algorithm + ":" + Convert.ToBase64String(envelope);
    }

    public string Open(string value, string purpose)
    {
        if (!value.StartsWith(Prefix, StringComparison.Ordinal))
            return value;
        var endOfAlgorithm = value.IndexOf(':', Prefix.Length);
        if (endOfAlgorithm < 0)
            throw new CryptographicException("Invalid protected value.");
        var key = DeriveKey(value[Prefix.Length..endOfAlgorithm]);
        byte[] envelope;
        try
        {
            envelope = Convert.FromBase64String(value[(endOfAlgorithm + 1)..]);
        }
        catch (FormatException error)
        {
            throw new CryptographicException("Invalid protected value.", error);
        }
        if (envelope.Length < 28)
            throw new CryptographicException("Invalid protected value.");
        var data = new byte[envelope.Length - 28];
        using var cipher = new AesGcm(key, 16);
        cipher.Decrypt(envelope.AsSpan(0, 12), envelope.AsSpan(28), envelope.AsSpan(12, 16),
            data, Encoding.UTF8.GetBytes(purpose));
        return Encoding.UTF8.GetString(data);
    }

    public string DisplayName(string first, string last, string table) =>
        $"{Open(first, table + ".first_name")} {Open(last, table + ".last_name")}";

    private byte[] DeriveKey(string algorithm)
    {
        if (!IsSupported(algorithm))
            throw new CryptographicException("Unknown encryption algorithm.");
        var derived = HMACSHA256.HashData(masterKey.Value, Encoding.UTF8.GetBytes("BeautySpace:" + algorithm));
        return algorithm == "AES-128-GCM" ? derived[..16] : derived;
    }

    private byte[] LoadKey(string directory)
    {
        Directory.CreateDirectory(directory);
        var path = Path.Combine(directory, "admin-master-key.dat");
        if (File.Exists(path))
            return protector.Unprotect(File.ReadAllBytes(path));

        var generated = RandomNumberGenerator.GetBytes(32);
        var temporary = Path.Combine(directory, Guid.NewGuid().ToString("N") + ".tmp");
        try
        {
            File.WriteAllBytes(temporary, protector.Protect(generated));
            File.Move(temporary, path);
            return generated;
        }
        catch (IOException) when (File.Exists(path))
        {
            return protector.Unprotect(File.ReadAllBytes(path));
        }
        finally
        {
            File.Delete(temporary);
        }
    }
}
