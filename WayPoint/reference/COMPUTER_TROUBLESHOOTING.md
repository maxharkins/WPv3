# Acquisition computer troubleshooting

Occasional Windows issues and operator workarounds for this computer.
Recorded on 2026-12-03 for infrequent reference.

## Chrome or Edge fails to open

The operator reports that stopping the following processes has restored browser
startup on this computer. Run these commands manually in PowerShell, then reopen
the browser:

```powershell
Get-Process -Name nview*,nwiz* -ErrorAction SilentlyContinue | Stop-Process -Force
Get-Process -Name chrome,msedge,ChatGPT -ErrorAction SilentlyContinue | Stop-Process -Force
```

Save work first: the second command forcibly closes Chrome, Edge, and ChatGPT,
including any open windows. These commands are a recorded workaround; the cause
of the startup problem has not been confirmed.

## High disk usage

The operator has observed heavy disk usage from **Dell Tech Hub** and
**MsMpEng** (Microsoft Defender Antivirus), and reports manually ending those
processes as a workaround.

Check Task Manager's **Disk** column to identify the process currently responsible.
The exact Dell Tech Hub executable/service name and the commands previously used
to stop these processes have not been recorded. MsMpEng is an antivirus process;
stopping it can interrupt protection and Windows may prevent it or restart it.

Keep these notes as manual troubleshooting reference; they are not part of
WayPoint startup or acquisition workflows.
