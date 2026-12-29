// Optionaler Anmeldeweg für eine eigene, kennwortgeschützte PFX-Datei.
// Nur die öffentliche Zertifikatsseite wird als X509Certificate2 geladen.
// MSAL fordert für jeden Tokenabruf eine neue, kurzlebige Client-Assertion an.
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Security;
using System.Security.Cryptography;
using System.Security.Cryptography.Pkcs;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json;
using System.Threading.Tasks;
using Microsoft.Identity.Client;

namespace Schulteam
{
    public sealed class PortablePfx : IDisposable
    {
        private readonly RSA signer;
        private readonly string app, audience, tenant, header;
        private readonly DateTimeOffset expires;
        private readonly object sync = new object();
        private bool disposed;

        public PortablePfx(string file, SecureString password, Guid tenantId, Guid clientId)
        {
            if (password == null || password.Length == 0 || tenantId == Guid.Empty || clientId == Guid.Empty)
                throw new ArgumentException("PFX-Kennwort oder App-Konfiguration fehlt.");
            if (new FileInfo(file).Length > 4 * 1024 * 1024)
                throw new InvalidDataException("Unerwartet große PFX-Datei.");
            app = clientId.ToString("D");
            tenant = tenantId.ToString("D");
            audience = "https://login.microsoftonline.com/" + tenant + "/oauth2/v2.0/token";
            signer = RSA.Create();
            var certificates = new List<X509Certificate2>();
            byte[] data = File.ReadAllBytes(file);
            var secret = new char[password.Length];
            IntPtr mem = IntPtr.Zero;
            try
            {
                mem = Marshal.SecureStringToCoTaskMemUnicode(password);
                Marshal.Copy(mem, secret, 0, secret.Length);
                var pfx = Pkcs12Info.Decode(data, out int used, skipCopy: true);
                if (used != data.Length || pfx.IntegrityMode != Pkcs12IntegrityMode.Password ||
                    !pfx.VerifyMac(secret.AsSpan()))
                    throw new CryptographicException("PFX-Integrität oder Kennwort ungültig.");

                int keys = 0;
                foreach (var section in pfx.AuthenticatedSafe)
                {
                    if (section.ConfidentialityMode == Pkcs12ConfidentialityMode.Password)
                        section.Decrypt(secret.AsSpan());
                    if (section.ConfidentialityMode != Pkcs12ConfidentialityMode.None)
                        throw new CryptographicException("Unbekanntes PFX-Format.");
                    foreach (var bag in section.GetBags())
                    {
                        if (bag is Pkcs12CertBag cert && cert.IsX509Certificate)
                            certificates.Add(cert.GetCertificate());
                        else if (bag is Pkcs12ShroudedKeyBag key && ++keys == 1)
                        {
                            var bytes = key.EncryptedPkcs8PrivateKey.Span;
                            signer.ImportEncryptedPkcs8PrivateKey(secret.AsSpan(), bytes, out int consumed);
                            if (consumed != bytes.Length) throw new CryptographicException();
                        }
                        else throw new CryptographicException("Eine PFX mit genau einem verschlüsselten RSA-Schlüssel verwenden.");
                    }
                }
                if (keys != 1 || signer.KeySize < 2048) throw new CryptographicException();
                var publicKey = signer.ExportSubjectPublicKeyInfo();
                string thumb = null;
                foreach (var cert in certificates)
                {
                    using var rsa = cert.GetRSAPublicKey();
                    if (rsa == null || !publicKey.AsSpan().SequenceEqual(rsa.ExportSubjectPublicKeyInfo())) continue;
                    if (thumb != null || cert.NotBefore.ToUniversalTime() > DateTime.UtcNow ||
                        cert.NotAfter.ToUniversalTime() <= DateTime.UtcNow)
                        throw new CryptographicException("Zertifikat ist nicht eindeutig oder nicht gültig.");
                    expires = cert.NotAfter.ToUniversalTime();
                    thumb = Encode(cert.GetCertHash(HashAlgorithmName.SHA256));
                }
                if (thumb == null) throw new CryptographicException("Kein passendes Zertifikat.");
                header = Encode(JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string, string>{
                    {"alg", "PS256"}, {"typ", "JWT"}, {"x5t#S256", thumb}
                }));
            }
            catch { signer.Dispose(); throw; }
            finally
            {
                Array.Clear(secret, 0, secret.Length);
                if (mem != IntPtr.Zero) Marshal.ZeroFreeCoTaskMemUnicode(mem);
                CryptographicOperations.ZeroMemory(data);
                foreach (var cert in certificates) cert.Dispose();
            }
        }

        private static string Encode(byte[] b) =>
            Convert.ToBase64String(b).TrimEnd('=').Replace('+', '-').Replace('/', '_');

        private Task<string> Sign(AssertionRequestOptions options)
        {
            if (options == null || !String.Equals(options.ClientID, app, StringComparison.OrdinalIgnoreCase) ||
                !String.Equals(options.TokenEndpoint, audience, StringComparison.OrdinalIgnoreCase) ||
                (!String.IsNullOrEmpty(options.TenantId) && !String.Equals(options.TenantId, tenant, StringComparison.OrdinalIgnoreCase)))
                throw new InvalidOperationException("Unerwartete App oder Tokenadresse.");
            options.CancellationToken.ThrowIfCancellationRequested();
            lock (sync)
            {
                var now = DateTimeOffset.UtcNow;
                if (disposed || now >= expires) throw new InvalidOperationException("Kein gültiges Zertifikat.");
                var body = JsonSerializer.SerializeToUtf8Bytes(new {
                    aud = audience, iss = app, sub = app, jti = Guid.NewGuid().ToString("D"),
                    nbf = now.AddSeconds(-30).ToUnixTimeSeconds(), iat = now.ToUnixTimeSeconds(),
                    exp = Math.Min(now.AddMinutes(5).ToUnixTimeSeconds(), expires.ToUnixTimeSeconds())
                });
                var signingInput = header + "." + Encode(body);
                byte[] signature = signer.SignData(Encoding.ASCII.GetBytes(signingInput),
                    HashAlgorithmName.SHA256, RSASignaturePadding.Pss);
                return Task.FromResult(signingInput + "." + Encode(signature));
            }
        }

        public Func<AssertionRequestOptions, Task<string>> Callback => Sign;
        public void Dispose()
        {
            lock (sync)
            {
                if (!disposed) { disposed = true; signer.Dispose(); }
            }
        }
    }
}
