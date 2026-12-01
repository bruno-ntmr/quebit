using QueBit.App.Shell;
using Velopack;

namespace QueBit.App;

/// <summary>
/// Entry point. Velopack runs first: during install, update and uninstall it calls QueBit with special arguments,
/// handles them in the hooks below and exits before any window appears.
/// </summary>
public static class Program
{
    [STAThread]
    public static void Main(string[] args)
    {
        VelopackApp.Build()
            .OnAfterInstallFastCallback(_ => FileAssociations.Register(Environment.ProcessPath!))
            .OnAfterUpdateFastCallback(_ => FileAssociations.Register(Environment.ProcessPath!))
            .OnBeforeUninstallFastCallback(_ => FileAssociations.Unregister())
            .Run();

        var app = new App();
        app.InitializeComponent();
        app.Run();
    }
}
