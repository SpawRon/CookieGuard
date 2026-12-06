using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

namespace Cg {
// Место окна на панели задач и поиск уже открытого окна.
//
// Окно CookieGuard живёт в powershell.exe. Для Windows это «Windows
// PowerShell»: два окна сливались в одну кнопку с чужим именем и
// пустым значком. Идентификатор приложения на самом окне вместе с
// командой перезапуска, именем и значком делает кнопку своей: имя
// «CookieGuard», значок программы, закрепление запускает CookieGuard.exe.
public static class AppId {
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    public static extern int SetCurrentProcessExplicitAppUserModelID(string id);

    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    struct PropertyKey { public Guid Fmt; public uint Pid; public PropertyKey(Guid f, uint p) { Fmt = f; Pid = p; } }

    [StructLayout(LayoutKind.Explicit)]
    struct PropVariant { [FieldOffset(0)] public ushort Vt; [FieldOffset(8)] public IntPtr Ptr; [FieldOffset(16)] public IntPtr Pad; }

    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore {
        [PreserveSig] int GetCount(out uint count);
        [PreserveSig] int GetAt(uint index, out PropertyKey key);
        [PreserveSig] int GetValue(ref PropertyKey key, out PropVariant value);
        [PreserveSig] int SetValue(ref PropertyKey key, ref PropVariant value);
        [PreserveSig] int Commit();
    }

    [DllImport("shell32.dll")]
    static extern int SHGetPropertyStoreForWindow(IntPtr hwnd, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IPropertyStore store);

    static readonly Guid AumidFmt = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");

    static void Put(IPropertyStore s, uint pid, string value) {
        PropertyKey k = new PropertyKey(AumidFmt, pid);
        PropVariant v = new PropVariant();
        v.Vt = 31; // VT_LPWSTR
        v.Ptr = Marshal.StringToCoTaskMemUni(value);
        try { s.SetValue(ref k, ref v); } finally { Marshal.FreeCoTaskMem(v.Ptr); }
    }

    // relaunch и icon — путь к CookieGuard.exe; пустые — только идентификатор
    public static bool SetWindowAppId(IntPtr hwnd, string id, string relaunch, string icon, string name) {
        Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
        IPropertyStore s;
        if (SHGetPropertyStoreForWindow(hwnd, ref iid, out s) != 0 || s == null) return false;
        try {
            // Команда, имя и значок идут вместе: без любого из них Windows
            // не берёт остальные
            if (!String.IsNullOrEmpty(relaunch) && !String.IsNullOrEmpty(icon)) {
                Put(s, 2, relaunch);   // RelaunchCommand
                Put(s, 4, name);       // RelaunchDisplayNameResource
                Put(s, 3, icon);       // RelaunchIconResource
            }
            Put(s, 5, id);             // ID — последним: по нему Windows перечитывает остальное
            return true;
        } finally { Marshal.ReleaseComObject(s); }
    }

    // ---------- уже открытое окно ----------
    delegate bool EnumProc(IntPtr hwnd, IntPtr lp);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr lp);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);

    // Видимое окно WPF с заголовком CookieGuard в чужом процессе powershell.exe
    public static IntPtr FindMainWindow(int exceptPid) {
        IntPtr found = IntPtr.Zero;
        EnumWindows(delegate (IntPtr h, IntPtr lp) {
            if (!IsWindowVisible(h)) return true;
            StringBuilder t = new StringBuilder(64);
            GetWindowText(h, t, t.Capacity);
            if (t.ToString() != "CookieGuard") return true;
            StringBuilder c = new StringBuilder(128);
            GetClassName(h, c, c.Capacity);
            if (!c.ToString().StartsWith("HwndWrapper[", StringComparison.Ordinal)) return true;
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if ((int)pid == exceptPid) return true;
            try { if (!Process.GetProcessById((int)pid).ProcessName.Equals("powershell", StringComparison.OrdinalIgnoreCase)) return true; }
            catch { return true; }
            found = h;
            return false;
        }, IntPtr.Zero);
        return found;
    }

    // Окно работает с правами администратора, значок в трее — без них,
    // и Windows не даёт обычному процессу двигать окно администратора
    // (ShowWindow молча не срабатывает). Окно само пропускает одно
    // сообщение — «покажись» — и поднимается по нему.
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern uint RegisterWindowMessage(string name);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint msg, IntPtr wp, IntPtr lp);
    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(int pid);
    [DllImport("user32.dll")] internal static extern bool ChangeWindowMessageFilterEx(IntPtr h, uint msg, uint action, IntPtr info);

    public static uint ShowMessage() { return RegisterWindowMessage("CookieGuard.ShowWindow"); }

    public static bool AskShow(IntPtr h) {
        if (h == IntPtr.Zero) return false;
        uint pid;
        GetWindowThreadProcessId(h, out pid);
        AllowSetForegroundWindow((int)pid);
        return PostMessage(h, ShowMessage(), IntPtr.Zero, IntPtr.Zero);
    }
}

// Слушает «покажись» в самом окне. Только это сообщение доходит до
// PowerShell: перехват каждого движения мыши сценарием тормозил бы окно.
public class ShowListener : System.Windows.Forms.NativeWindow {
    readonly int msg;
    public event EventHandler Show;
    public ShowListener(IntPtr h) {
        msg = (int)AppId.ShowMessage();
        AssignHandle(h);
        AppId.ChangeWindowMessageFilterEx(h, (uint)msg, 1, IntPtr.Zero); // MSGFLT_ALLOW
    }
    protected override void WndProc(ref System.Windows.Forms.Message m) {
        if (m.Msg == msg) {
            EventHandler e = Show;
            if (e != null) { try { e(this, EventArgs.Empty); } catch { } }
            m.Result = IntPtr.Zero;
            return;
        }
        base.WndProc(ref m);
    }
}
}
