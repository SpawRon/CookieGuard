using System;
using System.IO;
using System.Text;
using System.Threading;

namespace Cg {
// Отметка «жив» сторожа — из отдельного потока.
//
// Раньше отметку писал сам цикл сторожа между проходами. Один проход
// после запуска шёл до четырёх с половиной минут (обход копий, журнал
// безопасности, модули 200 процессов, проверка защиты), отметка
// старела через 90 секунд, и окно писало «Сторож молчит» про живого
// сторожа. Наблюдатель «поднимал» его запуском задачи, которая и так
// работала, — то есть ничего не делал, — а раз в 15 минут перезапускал,
// начиная тот же долгий первый проход заново.
//
// Теперь отметка значит одно: процесс жив. Как идёт работа, видно по
// этапу и времени последнего законченного прохода в той же строке:
//   время|v2|PID|метка кода|этап|этап с (ticks)|проход (ticks)|старт (ticks)
// Первые четыре поля прежние — старое окно читает строку как раньше.
public static class Beat {
    static Timer timer;
    static string path;
    static long stamp;
    static int pid;
    static long stageSince = DateTime.Now.Ticks;
    static long passEnd;
    static readonly long started = DateTime.Now.Ticks;
    static volatile string stage = "start";
    static readonly object gate = new object();

    public static string Stage { get { return stage; } }

    public static void Start(string heartbeatPath, long codeStamp, int procId, int periodMs) {
        path = heartbeatPath; stamp = codeStamp; pid = procId;
        WriteNow();
        timer = new Timer(delegate { WriteNow(); }, null, periodMs, periodMs);
    }

    public static void Stop() {
        Timer t = timer;
        timer = null;
        if (t != null) t.Dispose();
        lock (gate) { path = null; }
    }

    public static void SetStage(string name) {
        stage = name;
        Interlocked.Exchange(ref stageSince, DateTime.Now.Ticks);
    }

    public static void PassDone() {
        Interlocked.Exchange(ref passEnd, DateTime.Now.Ticks);
        SetStage("idle");
    }

    public static void WriteNow() {
        lock (gate) {
            if (path == null) return;
            string line = DateTime.Now.ToString("o") + "|v2|" + pid + "|" + stamp + "|" + stage + "|" +
                          Interlocked.Read(ref stageSince) + "|" + Interlocked.Read(ref passEnd) + "|" + started;
            // Через временный файл и замену: окно не должно прочесть
            // полстроки и решить, что сторож пропал
            string tmp = path + ".tmp";
            try {
                File.WriteAllText(tmp, line, new UTF8Encoding(false));
                if (File.Exists(path)) File.Replace(tmp, path, null);
                else File.Move(tmp, path);
            } catch {
                try { File.WriteAllText(path, line, new UTF8Encoding(false)); } catch { }
            }
        }
    }
}
}
