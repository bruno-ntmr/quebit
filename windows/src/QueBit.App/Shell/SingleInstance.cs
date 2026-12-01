using System.IO;
using System.IO.Pipes;
using System.Security.Principal;
using System.Text;

namespace QueBit.App.Shell;

/// <summary>
/// One QueBit per user. A second start (double-click on a .torrent file or a magnet link) hands its arguments to the
/// running instance over a named pipe and exits, like other torrent clients do.
/// </summary>
public sealed class SingleInstance : IDisposable
{
    private readonly Mutex _mutex;
    private readonly string _pipeName;
    private readonly CancellationTokenSource _cts = new();

    private SingleInstance(Mutex mutex, string pipeName)
    {
        _mutex = mutex;
        _pipeName = pipeName;
    }

    private static string Id(string suffix) =>
        $"QueBit-{WindowsIdentity.GetCurrent().User?.Value ?? Environment.UserName}{suffix}";

    /// <summary>Null when another instance is running; the arguments were sent to it.</summary>
    public static SingleInstance? TryStart(string[] args, string suffix = "")
    {
        var mutex = new Mutex(initiallyOwned: true, Id(suffix), out var createdNew);
        if (createdNew) return new SingleInstance(mutex, Id(suffix) + "-pipe");
        mutex.Dispose();
        try
        {
            using var client = new NamedPipeClientStream(".", Id(suffix) + "-pipe", PipeDirection.Out);
            client.Connect(3000);
            using var writer = new StreamWriter(client, Encoding.UTF8);
            writer.WriteLine(args.Length == 0 ? "--show" : string.Join('\n', args));
            writer.WriteLine("\u0004");
        }
        catch (Exception e) when (e is IOException or TimeoutException) { /* the other instance is closing */ }
        return null;
    }

    /// <summary>Calls <paramref name="onArgs"/> (on a pool thread) for every later start.</summary>
    public void Listen(Action<string[]> onArgs)
    {
        Task.Run(async () =>
        {
            while (!_cts.IsCancellationRequested)
            {
                try
                {
                    await using var server = new NamedPipeServerStream(_pipeName, PipeDirection.In, 1,
                                                                       PipeTransmissionMode.Byte, PipeOptions.Asynchronous);
                    await server.WaitForConnectionAsync(_cts.Token);
                    using var reader = new StreamReader(server, Encoding.UTF8);
                    var lines = new List<string>();
                    while (await reader.ReadLineAsync(_cts.Token) is { } line && line != "\u0004") lines.Add(line);
                    onArgs([.. lines]);
                }
                catch (OperationCanceledException) { return; }
                catch (IOException) { /* client went away mid-message */ }
            }
        });
    }

    public void Dispose()
    {
        _cts.Cancel();
        try { _mutex.ReleaseMutex(); } catch (ApplicationException) { }
        _mutex.Dispose();
    }
}
