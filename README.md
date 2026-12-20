# Herdr Communicate 0.1.0

English · [繁體中文](README.zh-TW.md)

Exchange information between two compatible Codex sessions in the same local Space in Herdr Desktop. A busy Codex session finishes its current turn first, and any terminal draft stays in place.

- **Ask** sends a question to another Codex session and brings its answer back to your current session.
- **Share** asks your current Codex session to summarize information and sends the summary to another session.

## Install

You need Windows, PowerShell 7.2 or later, Herdr Desktop, and a signed-in Codex CLI available from PowerShell. Tested with Herdr Desktop 0.1.21, herdr-core 0.1.23, and Codex CLI 0.179.0-alpha.5.1. This version supports Codex.

1. Download and extract **herdr-communicate-0.1.0.zip** from the GitHub Release.
2. In PowerShell 7, open the extracted **herdr-communicate-0.1.0** folder and run the command below.

   ~~~powershell
   .\install-desktop.ps1
   ~~~

3. In Herdr Desktop, press **Ctrl+Shift+P**, then search for and open **Communicate · Ask / Share**.

The installer starts the local App Server built into the Codex CLI. It requires no separate server installation or setup. To update, extract the new release and run the installer again. It reuses your existing settings.

## Uninstall or reinstall

From the extracted ZIP folder, run this in PowerShell 7:

~~~powershell
.\uninstall-desktop.ps1
~~~

If the Communicate window has unsent text, save that text and close the window first. After uninstalling, reopen the Command Palette and verify that **Communicate · Ask / Share** is gone. Settings, request history, and Codex drafts are preserved.

To reinstall, extract the ZIP you want and run **.\install-desktop.ps1** from that folder. Reopen the Command Palette, then open **Communicate · Ask / Share**. In 0.1.0, the English floating window shows **Select a target Codex tab**.

If you installed into a custom Herdr settings folder, use the same **-AppHome** value for both commands.

### Optional cleanup for Pi Send POC

If you previously installed the separate **Communicate · Pi Send POC** test mod, wait for its test to finish and close its window. In File Explorer, open the **mods** folder in your Herdr settings directory. The default is **%USERPROFILE%\.config\herdr-app\mods**. Move the **communicate-pi-poc** folder to any folder outside **mods**. Reopen the Command Palette and check that **Communicate · Pi Send POC** is gone. The main Communicate mod stays available.

## Get started

1. In a local Space, open **Communicate · Ask / Share** and click **Open a Communicate Codex tab**. This works from a regular shell or a Codex tab that is not connected.
2. In the new tab, open **Communicate · Ask / Share** again and click **Open a Communicate Codex tab**. You now have two compatible Codex tabs in the same Space.
3. Switch to the tab you want to send from and open **Communicate · Ask / Share** again.

If you already have two compatible tabs connected to the same local service, you can send from either tab. You can keep using your original Codex tabs and drafts.

## Send and check a request

1. Choose **Ask** or **Share**.
2. Under **Select a target Codex tab**, click the target tab. You can also search by tab name, then press **Enter** to select the highlighted tab. If names repeat, Communicate adds the tab or pane number to tell them apart.
3. The list closes and the chosen tab shows **Selected**. Click **Change** to pick another tab. Enter your question or what to share, then click **Send** or press **Ctrl+Enter** in the text area.
4. Reopen Communicate to see recent requests. **Delivered** means the result reached its destination. Ask results appear in the source session. Share results appear in the target session.

Drag the **Herdr Communicate** title bar to move the window. Drag **◢** at the bottom-right edge to resize it. The window remembers its position and size.

## Troubleshooting

- **Communicate is missing.** Reopen the Command Palette. If it still does not appear, check that the folder printed by the installer is under the settings folder for the Herdr instance you are using.
- **The target tab is missing or cannot send.** Clear the search and confirm both Codex tabs are in the same local Space. To send, both tabs must be connected to the same App Server. Use **Open a Communicate Codex tab** if you need a connected tab.
- **The request is Unconfirmed.** Reopen Communicate in the original Space to look up that request. Wait for confirmation before submitting the same request again.

### Optional installer settings

If Herdr uses a custom settings folder, run **.\install-desktop.ps1 -AppHome 'C:\path\to\herdr-app'**. If you already have a compatible local App Server, run **.\install-desktop.ps1 -EndpointFile 'C:\path\to\endpoint.json'**. The settings file must contain **Endpoint** and **TokenFile**.

To switch from a custom endpoint back to the service started by the installer, run **.\install-desktop.ps1 -UseManagedServer**, then open new Communicate Codex tabs.
