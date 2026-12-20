# Herdr Communicate 0.1.0

English · [繁體中文](README.zh-TW.md)

Exchange information between Codex tabs in the same local Herdr Desktop Space. A busy Codex session finishes its current turn first, and terminal drafts stay in place.

- **Ask** sends a question to another Codex session and brings its answer back to your current session.
- **Share** asks your current Codex session to summarize information and sends the summary to another session.

## Install

You need Windows, PowerShell 7.2 or later, Herdr Desktop, and a signed-in Codex CLI available from PowerShell. Tested with Herdr Desktop 0.1.21, herdr-core 0.1.23, and Codex CLI 0.179.0.

1. Download and extract **herdr-communicate-0.1.0.zip** from the GitHub Release.
2. In PowerShell 7, open the extracted **herdr-communicate-0.1.0** folder and run the command below.

   ~~~powershell
   .\install-desktop.ps1
   ~~~

3. In a local Herdr Space, open the **+** menu in the tab bar. On the first open after installing, give Herdr a moment to refresh the menu, then select **Codex**. Repeat to open a second Codex tab in the same Space.
4. From either new tab, press **Ctrl+Shift+P** and open **Communicate · Ask / Share**.

Installation enables Communicate for new Windows-local tabs opened from Herdr’s **+ → Codex** menu. This is a one-time setup. Codex’s built-in service starts automatically when needed. To update, extract the new ZIP and run the installer again. It reuses your existing settings and request history.

Tabs already open when you install keep their current sessions and drafts. Tabs already connected to Communicate can continue to send. To use Send from an ordinary Codex tab opened before installation, open a new tab from **+ → Codex** and leave the original tab open for its conversation and draft.

## Uninstall or reinstall

From the extracted ZIP folder, run this in PowerShell 7:

~~~powershell
.\uninstall-desktop.ps1
~~~

If the Communicate window has unsent text, save that text and close the window first. After uninstalling, reopen the Command Palette and verify that **Communicate · Ask / Share** is gone. The **+ → Codex** menu returns to its previous launch behavior. Your settings, request history, and Codex drafts are preserved.

To reinstall, extract the ZIP and run **.\install-desktop.ps1** from that folder. Open two new tabs with **+ → Codex** in the same local Space. From either tab, open **Communicate · Ask / Share** and check that you can select the other one.

If you installed into a custom Herdr settings folder, use the same **-AppHome** value for both commands.

### Optional cleanup for Pi Send POC

If you previously installed the separate **Communicate · Pi Send POC** test mod, wait for its test to finish and close its window. In File Explorer, open the **mods** folder in your Herdr settings directory. The default is **%USERPROFILE%\.config\herdr-app\mods**. Move the **communicate-pi-poc** folder to any folder outside **mods**. Reopen the Command Palette and check that **Communicate · Pi Send POC** is gone. The main Communicate mod stays available.

## Send and check a request

1. Choose **Ask** or **Share**.
2. Under **Select a target Codex tab**, click the target tab. You can also search by tab name, then press **Enter** to select the highlighted tab. If names repeat, Communicate adds the tab or pane number to tell them apart.
3. The list closes and the chosen tab shows **Selected**. Click **Change** to pick another tab. Enter your question or what to share, then click **Send** or press **Ctrl+Enter** in the text area.
4. Reopen Communicate to see recent requests. **Delivered** means the result reached its destination. Ask results appear in the source session. Share results appear in the target session.

Drag the **Herdr Communicate** title bar to move the window. Drag **◢** at the bottom-right edge to resize it. The window remembers its position and size.

## Troubleshooting

- **Communicate is missing.** Reopen the Command Palette. If it still does not appear, check that the folder printed by the installer is under the settings folder for the Herdr instance you are using.
- **The target tab is missing or cannot send.** Clear the search and check that both tabs were opened from **+ → Codex** after installation and are in the same local Space. Starting Codex by typing `codex` in a shell uses your usual CLI setup.
- **Herdr already has a custom Codex launch command.** The installer reports the settings file. Back up that file, remove the custom Codex launch command as directed by the installer, then run the installer once more.
- **The request is Unconfirmed.** Reopen Communicate in the original Space to look up the saved request. If the original request ID cannot be found, the request stays **Unconfirmed**. Leave it in place to avoid duplicate sends.

### Optional installer settings

If Herdr uses a custom settings folder, run **.\install-desktop.ps1 -AppHome 'C:\path\to\herdr-app'**. If you already have a compatible local App Server, run **.\install-desktop.ps1 -EndpointFile 'C:\path\to\endpoint.json'**. The settings file must contain **Endpoint** and **TokenFile**.

To switch from a custom endpoint back to the built-in Codex service, run **.\install-desktop.ps1 -UseManagedServer**, then open new tabs from **+ → Codex**.
