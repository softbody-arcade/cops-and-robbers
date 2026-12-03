using System;
using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;

public static class StationFile
{
    [Flags]
    private enum SecurityInfo : uint
    {
        Owner = 1, Group = 2, Dacl = 4, Label = 16, Attribute = 32, Scope = 64,
        ProcessTrustLabel = 128, AccessFilter = 256
    }

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool GetFileSecurity(string path, SecurityInfo info, [Out] byte[] descriptor,
        uint length, out uint required);

    private static byte[] AccessRules(string path)
    {
        const SecurityInfo access = SecurityInfo.Owner | SecurityInfo.Group | SecurityInfo.Dacl |
            SecurityInfo.Label | SecurityInfo.Attribute | SecurityInfo.Scope |
            SecurityInfo.ProcessTrustLabel | SecurityInfo.AccessFilter;
        uint length;
        GetFileSecurity(path, access, null, 0, out length);
        if (Marshal.GetLastWin32Error() != 122) throw new Win32Exception();
        var descriptor = new byte[length];
        if (!GetFileSecurity(path, access, descriptor, length, out length)) throw new Win32Exception();
        return descriptor;
    }

    private static void Check(string source, string destination)
    {
        if (source.Length == 0) return;
        const FileAttributes unsupported = FileAttributes.Directory | FileAttributes.ReparsePoint |
            FileAttributes.Encrypted | FileAttributes.ReadOnly;
        if ((File.GetAttributes(source) & unsupported) != 0 ||
            !AccessRules(source).SequenceEqual(AccessRules(destination)))
            throw new IOException("Station file access would change.");
    }

    public static void Run(TextReader input)
    {
        string source = input.ReadLine();
        string destination = input.ReadLine();
        string hex = input.ReadLine();
        byte[] content = new byte[hex.Length / 2];
        for (int i = 0; i < content.Length; ++i)
            content[i] = byte.Parse(hex.Substring(i * 2, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture);

        using (var file = new FileStream(destination, FileMode.CreateNew, FileAccess.Write, FileShare.Read))
        {
            try { Check(source, destination); }
            catch
            {
                file.Close();
                File.Delete(destination);
                throw;
            }
            file.Write(content, 0, content.Length);
        }
    }
}
