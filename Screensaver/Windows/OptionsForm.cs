using System;
using System.Drawing;
using System.Windows.Forms;

namespace ParkWaitSaver
{
    /// <summary>The screen saver's Settings dialog: home server address and key.</summary>
    internal sealed class OptionsForm : Form
    {
        private readonly TextBox _address;
        private readonly TextBox _key;

        public OptionsForm()
        {
            SaverOptions options = SaverOptions.Load();

            Text = "ParkWait screensaver";
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            AutoScaleMode = AutoScaleMode.Dpi;
            AutoScaleDimensions = new SizeF(96F, 96F);
            ClientSize = new Size(480, 190);
            Font = new Font("Segoe UI", 9F);

            var intro = new Label
            {
                Text = "Home server address and key. Leave both blank to use ThemeParks.wiki.",
                Location = new Point(16, 14),
                Size = new Size(448, 36),
            };

            var addressLabel = new Label
            {
                Text = "Address",
                Location = new Point(16, 62),
                Size = new Size(70, 20),
                TextAlign = ContentAlignment.MiddleRight,
            };
            _address = new TextBox
            {
                Location = new Point(96, 60),
                Size = new Size(368, 23),
                Text = options.Address,
                PlaceholderText = "IP or host, optional :port",
            };

            var keyLabel = new Label
            {
                Text = "Key",
                Location = new Point(16, 98),
                Size = new Size(70, 20),
                TextAlign = ContentAlignment.MiddleRight,
            };
            _key = new TextBox
            {
                Location = new Point(96, 96),
                Size = new Size(368, 23),
                Text = options.Key,
                UseSystemPasswordChar = true,
                PlaceholderText = "pw1.…",
            };

            var save = new Button
            {
                Text = "Save",
                Location = new Point(288, 144),
                Size = new Size(84, 30),
            };
            save.Click += OnSave;

            var cancel = new Button
            {
                Text = "Cancel",
                Location = new Point(380, 144),
                Size = new Size(84, 30),
                DialogResult = DialogResult.Cancel,
            };

            Controls.AddRange(new Control[] { intro, addressLabel, _address, keyLabel, _key, save, cancel });
            AcceptButton = save;
            CancelButton = cancel;
        }

        private void OnSave(object? sender, EventArgs e)
        {
            var options = new SaverOptions { Address = _address.Text, Key = _key.Text };
            try
            {
                options.Save();
            }
            catch (Exception ex)
            {
                MessageBox.Show(this, "Couldn't save the options: " + ex.Message, "ParkWait",
                    MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            DialogResult = DialogResult.OK;
            Close();
        }
    }
}
