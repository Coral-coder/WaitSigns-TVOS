using System;
using System.Collections.Generic;
using System.Windows.Forms;

namespace ParkWaitSaver
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            string mode = ParseMode(args);
            switch (mode)
            {
                case "s":
                    RunSaver();
                    return 0;
                case "p":
                    // No preview in the little monitor picture.
                    return 0;
                case "a":
                    return 0;
                default:
                    using (var dialog = new OptionsForm())
                    {
                        dialog.ShowDialog();
                    }
                    return 0;
            }
        }

        /// <summary>
        /// Windows passes /s, /c, /c:1234, /p 1234 and so on, with any case, sometimes with '-'.
        /// Only the letter matters here.
        /// </summary>
        private static string ParseMode(string[] args)
        {
            if (args.Length == 0) return "c";
            string first = args[0].Trim().ToLowerInvariant();
            first = first.TrimStart('/', '-');
            if (first.Length == 0) return "c";
            return first.Substring(0, 1);
        }

        private static void RunSaver()
        {
            var controller = new SaverController(SaverOptions.Load());
            var forms = new List<SaverForm>();
            foreach (Screen screen in Screen.AllScreens)
            {
                forms.Add(new SaverForm(controller, screen.Bounds));
            }
            controller.AttachForms(forms);

            var context = new ApplicationContext();
            foreach (SaverForm form in forms)
            {
                form.FormClosed += (_, _) => context.ExitThread();
                form.Show();
            }
            controller.Start();
            Application.Run(context);
            controller.Dispose();
        }
    }
}
