# Veeam Plug-in Cleanup

`Remove-VeeamPlugins.ps1` is an interactive, menu-driven PowerShell script that removes Veeam Backup & Replication plug-ins from a Windows backup server.

## What it does

1. Reads Programs and Features (the Windows uninstall registry keys) to find installed Veeam plug-ins. Only entries whose name contains both "Veeam" and "Plug-in" are considered. The main Veeam Backup & Replication product is never touched. A few of its own parts are also named like plug-ins; they get their own group with a warning (see below).
2. Sorts what it finds into groups:
   - Hypervisor / platform plug-ins (Nutanix AHV, Proxmox VE, oVirt KVM / RHV / OLVM, Scale Computing HyperCore, Xen (XenServer / XCP-ng), Universal Hypervisor API (Platform9, VergeOS), HPE Morpheus VM Essentials, Sangfor aSV, KubeVirt, OpenStack / Virtuozzo)
   - Public cloud plug-ins (AWS, Microsoft Azure, Google Cloud)
   - Storage plug-ins (Dell, Pure, Hitachi, Huawei, IBM, INFINIDAT, Fujitsu, DataCore, Lenovo, Western Digital)
   - Enterprise application plug-ins (Oracle RMAN, SAP HANA, SAP on Oracle, IBM Db2)
   - Other plug-ins (vSphere Client, Kasten, Microsoft Entra ID)
   - Parts of Veeam Backup & Replication, normally kept (Updater plug-ins, Plug-in Worker, Enterprise Applications Redistributable, DataAI Command Platform). "Remove ALL" in another group never takes these.
   - Other Veeam plug-ins: anything installed that matches none of the above, so nothing is hidden
3. Walks you through removing them:
   - Pick a group from the menu. Only groups with something installed can be picked.
   - The plug-ins in that group are listed, and you're asked **Remove ALL? (Y/N)**.
     - **Y** removes them all.
     - **N** shows a numbered list. Enter one or more numbers (e.g. `1,3`), then confirm. After each removal you're asked whether there are others in the group to remove.
   - Once you're done with a group, you're asked whether you want to remove any other plug-ins, and the group menu is shown again with what's left.
4. Before the first uninstall it checks that the Veeam console is closed, and offers to stop the running Veeam services. At the end it offers to start them again.
5. Prints a summary and writes a log.

## Usage

Run on the Veeam Backup & Replication server from an **elevated** PowerShell session (Run as Administrator). Make sure no jobs are running.

Try a dry run first. It shows exactly what would be uninstalled, without changing anything:

```powershell
.\Remove-VeeamPlugins.ps1 -DryRun
```

Then do the real run:

```powershell
.\Remove-VeeamPlugins.ps1
```

If the execution policy blocks the script:

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\Remove-VeeamPlugins.ps1
```

| Parameter | Description |
|---|---|
| `-DryRun` | Show what would be removed. Nothing is uninstalled and no services are stopped. |
| `-LogDirectory <path>` | Where logs go. Default: a `Logs` folder next to the script. |

## How plug-ins are removed

- **MSI installs** (the usual case) are removed silently with `msiexec /x {ProductCode} /qn /norestart`. Each one writes a verbose msiexec log to the log folder.
- **Veeam 13 plug-ins that use `Veeam.Uninstaller.exe`** (for example Proxmox VE and KubeVirt) are also removed with `msiexec`. `Veeam.Uninstaller.exe` always opens a window: it has no documented silent switch. It works from a `config.xml` that lists the plug-in's MSI packages, so the script reads the same file and removes the same packages with `/qn /norestart`. If that file or the packages can't be found, the script opens Veeam's window instead and you follow its prompts.
- **Other non-MSI installs** use the registered silent uninstall command if there is one. Otherwise the script adds `/uninstall /quiet /norestart` for setup bundles in the Package Cache, or `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART` for Inno Setup. If it doesn't recognise the uninstaller, it opens it without asking first, and you follow its prompts.
- After each uninstall, the script checks that the plug-in has gone from Programs and Features. If it's still listed, it's reported as Failed.
- Exit code 3010 (reboot required) is treated as success, and the summary tells you a reboot is needed.

## Notes

- Removing a plug-in doesn't delete its backups. Jobs that use that plug-in stop working, though, so disable or delete those jobs and remove any related workers or appliances in the console first.
- Plug-in display names vary slightly between versions. If a plug-in shows up under "Other Veeam plug-ins", it can still be removed from there. You can also add its name to the `$Script:Catalogue` patterns at the top of the script.
- Enterprise application plug-ins usually live on the database servers, not the backup server. On Linux they're packages (`rpm -qa | grep -i veeam` or `dpkg -l | grep -i veeam`), and this script doesn't cover them.

## License

Released under the [MIT License](LICENSE). Provided as is, without warranty: test with `-DryRun` before using it on a production server.
