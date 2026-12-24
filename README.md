# Domain Controller LDAPS Certificate Automation

[![License](https://img.shields.io/badge/License-MIT-green)](https://github.com/richardhicks/ldaps/blob/main/LICENSE)

Automates binding autoenrolled certificates to the NTDS service certificate store on Windows Server domain controllers deployed behind a load balancer, so the certificate for a highly available LDAP over TLS (LDAPS) service renews without manual intervention.

## Overview

Active Directory Domain Services (AD DS) preferentially uses certificates in the NTDS service's personal certificate store for LDAPS. Certificates enrolled or renewed through autoenrollment land in the local machine personal store, not the NTDS store, so they are not used for LDAPS until they are copied there. Left unattended, a renewed certificate sits unused while LDAPS continues to serve the expiring one.

These scripts are designed for domain controllers placed behind a load balancer to provide a highly available LDAPS service. In that design, clients connect to a single LDAPS service name (for example, `ldaps.lab.richardhicks.net`) that resolves to the load balancer's virtual IP address rather than to an individual domain controller. Every domain controller in the pool must therefore present a certificate that includes the LDAPS service name in the subject alternative name. That certificate is typically issued from a dedicated template alongside the default domain controller certificate, leaving multiple server authentication certificates in the local machine store. The scripts select the certificate by template and by the presence of the LDAPS service name, so each domain controller consistently serves the certificate the load balancer and its clients expect. Include the domain controller's own FQDN in the certificate as well. Microsoft lists it as a requirement for LDAPS certificates, and clients that connect directly to a domain controller by name need it. In testing, AD DS served a certificate from the NTDS store without it, so the scripts do not check for this name.

Two scripts work together to close that gap:

| Script | Purpose |
|--------|---------|
| `Update-DcLdapsCertificate.ps1` | Finds the most recently issued valid certificate from a specified template that includes the LDAPS service name in the subject alternative name, binds it to the NTDS service store, removes any previous certificates, and verifies LDAPS is serving the new certificate |
| `Register-DcLdapsCertificateTask.ps1` | Installs `Update-DcLdapsCertificate.ps1` and registers a scheduled task that runs it when a new server authentication certificate is installed on the domain controller, at startup, and daily |

> **Important:** Both scripts must be run on the domain controller itself. They operate on the local certificate stores and the local AD DS instance and do not support remote targets.

## Requirements

- Windows Server domain controller with Windows PowerShell 5.1. PowerShell 7 is not supported
- Must be run as Administrator
- A version 2 or later certificate template configured for domain controller LDAPS that includes the Server Authentication enhanced key usage and allows both of the following names in the subject alternative name:
  - The LDAPS service name (for example, `ldaps.lab.richardhicks.net`), so clients connecting through the load balancer can validate the certificate
  - The domain controller's own FQDN (for example, `dc1.lab.richardhicks.net`), which is recommended but not checked by the scripts
- A DNS record for the LDAPS service name that resolves to the load balancer's virtual IP address
- Certificate autoenrollment configured so domain controllers enroll and renew certificates from that template
- Certificate revocation information (CRL or OCSP) that is reachable from the domain controller

No additional PowerShell modules are required.

### Certificate Names

The LDAPS service name is the only name supplied to the scripts, and the only one they check for. The other names are specified when the certificate is requested. The certificate in the NTDS store is used for every LDAPS connection to the domain controller, not only load balanced connections, so include every name clients use to connect.

| Name | Example | Purpose |
|------|---------|---------|
| LDAPS service FQDN | `ldaps.lab.richardhicks.net` | Required by the scripts. Used by clients connecting through the load balancer |
| Domain controller FQDN | `dc1.lab.richardhicks.net` | Recommended. Used by clients connecting directly to a domain controller |
| Domain FQDN | `lab.richardhicks.net` | Optional. Used by clients configured with the domain name as the LDAP server |
| Domain controller hostname | `dc1` | Optional. Used by clients connecting with the short name |
| LDAPS service short name | `ldaps` | Optional. Used by clients connecting with the short service name |

## Quick Start

Copy both scripts to the same folder on each domain controller in the load balanced pool, then run the following from an elevated Windows PowerShell session:

```powershell
# Preview which certificate would be bound
.\Update-DcLdapsCertificate.ps1 -TemplateName 'LDAPS' -LdapsServiceName 'ldaps.lab.richardhicks.net' -WhatIf

# Register the scheduled task
.\Register-DcLdapsCertificateTask.ps1 -TemplateName 'LDAPS' -LdapsServiceName 'ldaps.lab.richardhicks.net'

# Bind the current certificate now instead of waiting for the next run
Start-ScheduledTask -TaskName 'Update DC LDAPS Certificate'
```

From then on, each certificate renewal runs `Update-DcLdapsCertificate.ps1` automatically.

## Update-DcLdapsCertificate.ps1

Binds the most recently issued valid certificate from a specified certificate template and containing the LDAPS service name to the NTDS service certificate store.

### Parameters

| Parameter | Required | Description |
|-----------|----------|-------------|
| `TemplateName` | Yes, unless `TemplateOid` is used | Name or display name of the certificate template used to issue the LDAPS certificate. The name is resolved to the template's object identifier (OID) using Active Directory on each run |
| `TemplateOid` | Yes, unless `TemplateName` is used | OID of the certificate template used to issue the LDAPS certificate. Find it in the Certificate Templates console (`certtmpl.msc`) on the Extensions tab of the template under Certificate Template Information |
| `LdapsServiceName` | Yes | Fully qualified DNS name clients use to connect to the load balanced LDAPS service, for example `ldaps.lab.richardhicks.net`. Only certificates that include this name in the subject alternative name are considered. Specify internationalized names in Punycode format |
| `KeepExisting` | No | Keeps other certificates in the NTDS service store. By default, all certificates other than the selected certificate are removed. When more than one certificate is present, AD DS may continue to serve another certificate, such as one that expires later. If so, event 2002 is logged and the script exits with code 2 on every run until the other certificates are removed |
| `ExpirationWarningDays` | No | Number of days before the selected certificate expires to begin reporting a warning. Defaults to 14 days or 10 percent of the certificate's lifetime, whichever is less. For example, the warning begins 14 days before a one-year certificate expires and about 1.4 days before a 14-day certificate expires. A specified value is used as is, regardless of the certificate's lifetime. Specify 0 to disable the warning. Use a value shorter than the template's renewal period, otherwise the warning is reported before autoenrollment is due to renew the certificate |

### What the Script Does

1. Verifies the computer is a domain controller and, if a template name was specified, resolves it to its OID. The script terminates if the template is not found, if more than one template has the same display name, or if it is a version 1 template
2. Searches the local machine personal certificate store for certificates issued from the template and evaluates each one. A certificate qualifies only if it is time valid, has a private key that passes a signing test, includes the Server Authentication enhanced key usage, contains the LDAPS service name in the subject alternative name, and passes chain validation, including an online revocation check
3. Selects the most recently issued qualifying certificate. If no certificate qualifies, the script terminates before making any changes. If the selected certificate expires within the expiration warning period (see `-ExpirationWarningDays`), a warning is reported
4. Reads the certificates currently bound to the NTDS service store. If the selected certificate is already bound, the import step is skipped
5. Imports the selected certificate into the NTDS service store and reads the store back to confirm it was added. If verification fails, or the import is declined when using `-Confirm`, no existing certificates are removed
6. Removes any other certificates from the NTDS service store unless `-KeepExisting` is specified. Certificates and private keys in the local machine store are not affected
7. Signals AD DS to reload its server certificate using the `renewServerCertificate` rootDSE operation
8. Performs a TLS handshake to port 636 on the domain controller itself and warns if the certificate being served is not the selected certificate. The check is repeated for a short time to allow AD DS to load the new certificate

> **Note:** The TLS handshake confirms which certificate the domain controller is serving. It does not test the load balancer or confirm that clients trust the certificate. Test those from a client using the LDAPS service name.

### Exit Codes

| Exit Code | Meaning |
|-----------|---------|
| 0 | Completed successfully, or no changes were made because `-WhatIf` was used or the import was declined |
| 1 | Terminated with an error |
| 2 | Completed with a problem. The selected certificate expires soon, a previous certificate could not be removed, or LDAPS could not be verified to be serving the new certificate. An expiration warning does not affect the exit code when using `-WhatIf` |

When run by the scheduled task, the exit code is shown as the task's last run result.

### Logging

A transcript of each run, including `-WhatIf` runs, is written to `%ProgramData%\RMHCI\PowerShell\Update-DcLdapsCertificate.log`. It records each certificate evaluated and why it was accepted or rejected, the contents of the NTDS service store before any change, each decision made, and a completion summary. Certificates that have no subject, such as those issued from the default Kerberos Authentication template, are identified by the first DNS name in the subject alternative name. The log file is overwritten on each run.

Key outcomes are also written to the Application event log using the event source `Update-DcLdapsCertificate`, which is registered automatically on first run. If the event source cannot be registered, a warning is recorded in the transcript and the script continues. Transcript entries carry the same event ID so the two logs can be correlated.

| Event ID | Level | Meaning |
|----------|-------|---------|
| 1000 | Information | New certificate imported into the NTDS service store and verified |
| 1001 | Information | Selected certificate is already bound to the NTDS service store. No import required |
| 1002 | Information | Previous certificate removed from the NTDS service store |
| 1003 | Information | LDAPS verified to be serving the selected certificate |
| 2000 | Warning | Previous certificate not found in the NTDS service store during cleanup |
| 2001 | Warning | Unable to signal AD DS to reload its server certificate |
| 2002 | Warning | LDAPS is serving a certificate other than the selected certificate |
| 2003 | Warning | Unable to complete a TLS handshake to verify the LDAPS certificate |
| 2004 | Warning | Unable to remove a previous certificate from the NTDS service store |
| 2005 | Warning | The selected certificate expires soon. The event lists any other certificates issued from the template and the reason each was rejected |
| 3000 | Error | The script terminated with an error. If no certificate qualified, the event lists each certificate issued from the template and the reason it was rejected |

For monitoring, alert on event IDs 2002, 2003, 2004, 2005, and 3000.

### Examples

**Bind the most recently issued certificate from the template:**

```powershell
.\Update-DcLdapsCertificate.ps1 -TemplateName 'LDAPS' -LdapsServiceName 'ldaps.lab.richardhicks.net'
```

**Preview the changes without making them:**

```powershell
.\Update-DcLdapsCertificate.ps1 -TemplateName 'LDAPS' -LdapsServiceName 'ldaps.lab.richardhicks.net' -WhatIf
```

**Identify the template by its OID:**

```powershell
.\Update-DcLdapsCertificate.ps1 -TemplateOid '1.3.6.1.4.1.311.21.8.8722825.6961687.14830235.11733548.12561660.205.9081263.14230042' -LdapsServiceName 'ldaps.lab.richardhicks.net'
```

## Register-DcLdapsCertificateTask.ps1

Installs `Update-DcLdapsCertificate.ps1` in a protected folder and registers a scheduled task to run it.

### Parameters

| Parameter | Required | Description |
|-----------|----------|-------------|
| `TemplateName` | Yes, unless `TemplateOid` is used | Name or display name of the certificate template used to issue the LDAPS certificate. If the name contains any of the characters `"` `\` `%` `$` or begins with a dash, use `TemplateOid` instead |
| `TemplateOid` | Yes, unless `TemplateName` is used | OID of the certificate template used to issue the LDAPS certificate |
| `LdapsServiceName` | Yes | Fully qualified DNS name clients use to connect to the load balanced LDAPS service, for example `ldaps.lab.richardhicks.net` |
| `ScriptPath` | No | Path to `Update-DcLdapsCertificate.ps1`, or to the folder that contains it. Defaults to the same folder as this script |
| `TaskName` | No | Name of the scheduled task. Defaults to `Update DC LDAPS Certificate` |
| `KeepExisting` | No | Passes `-KeepExisting` to `Update-DcLdapsCertificate.ps1` so other certificates in the NTDS service store are not removed |
| `ExpirationWarningDays` | No | Passes `-ExpirationWarningDays` to `Update-DcLdapsCertificate.ps1`. If not specified, the default in that script is used, which is 14 days or 10 percent of the certificate's lifetime, whichever is less |
| `RequireValidSignature` | No | Terminates without making changes if `Update-DcLdapsCertificate.ps1` does not have a valid signature. By default, only a warning is reported |
| `EnableAutoEnrollmentLogging` | No | Enables detailed autoenrollment logging in the Application log by setting the `AEEventLogLevel` registry value to 0. This machine-wide setting is useful for troubleshooting but is not required for the task to work |

The template, LDAPS service name, `KeepExisting`, and `ExpirationWarningDays` settings are stored in the scheduled task and passed to `Update-DcLdapsCertificate.ps1` each time it runs.

### What the Script Does

1. Verifies that the computer is a domain controller, that a compatible version of `Update-DcLdapsCertificate.ps1` exists at the specified path, and, if a template name was specified, that the template exists in Active Directory. Warns if the script does not have a valid signature, or terminates if `-RequireValidSignature` is specified
2. Ensures the `Microsoft-Windows-CertificateServicesClient-Lifecycle-System/Operational` event log is enabled. It is enabled by default, but is re-enabled if it has been turned off
3. Enables autoenrollment logging if `-EnableAutoEnrollmentLogging` is specified
4. Copies `Update-DcLdapsCertificate.ps1` to `%ProgramFiles%\RMHCI\Scripts`. The task runs as SYSTEM, so it runs this copy from a folder that only administrators can change
5. Registers the scheduled task to run as SYSTEM with highest privileges. An existing task with the same name is replaced
6. Confirms the task was registered with the expected triggers, and removes it if not

A transcript of each run is written to `%ProgramData%\RMHCI\PowerShell\Register-DcLdapsCertificateTask.log`.

### When the Task Runs

| Trigger | When | Purpose |
|---------|------|---------|
| Certificate installation | One minute after event ID 1006 is logged for a machine certificate with the Server Authentication enhanced key usage. This event is logged for both new and renewed certificates | Binds a new certificate as soon as it is installed. The delay allows autoenrollment to finish writing the certificate and private key |
| Startup | Five minutes after the domain controller starts | Retries an update that was missed or failed |
| Daily | Between 3:00 AM and 4:00 AM local time, including after daylight saving time changes | Retries an update that was missed or failed, for example because a CRL was temporarily unreachable |

Only one instance runs at a time, with a 30 minute execution time limit. If the task is triggered while it is already running, the new run is queued.

### Examples

**Register the task using the update script in the same folder:**

```powershell
.\Register-DcLdapsCertificateTask.ps1 -TemplateName 'LDAPS' -LdapsServiceName 'ldaps.lab.richardhicks.net'
```

**Register the task using an update script in a different folder:**

```powershell
.\Register-DcLdapsCertificateTask.ps1 -TemplateName 'LDAPS' -LdapsServiceName 'ldaps.lab.richardhicks.net' -ScriptPath 'C:\Scripts'
```

**Preview the changes without making them:**

```powershell
.\Register-DcLdapsCertificateTask.ps1 -TemplateName 'LDAPS' -LdapsServiceName 'ldaps.lab.richardhicks.net' -WhatIf
```

**Require a valid signature and change the expiration warning:**

```powershell
.\Register-DcLdapsCertificateTask.ps1 -TemplateName 'LDAPS' -LdapsServiceName 'ldaps.lab.richardhicks.net' -ExpirationWarningDays 7 -RequireValidSignature
```

## Verifying a Renewal

To test the process without waiting for autoenrollment, renew the certificate manually using its thumbprint:

```powershell
certreq.exe -enroll -machine -q -cert <thumbprint> renew
```

Wait about two minutes, then check the results:

```powershell
# The result should be 0
Get-ScheduledTaskInfo -TaskName 'Update DC LDAPS Certificate' | Format-List -Property LastRunTime, LastTaskResult

# Event IDs 1000, 1002, and 1003 should be logged
Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Update-DcLdapsCertificate' } -MaxEvents 3 | Format-Table -Property TimeCreated, Id, Message -Wrap

# Lists the thumbprint of each certificate in the NTDS service store
(Get-ChildItem -Path HKLM:\SOFTWARE\Microsoft\Cryptography\Services\NTDS\SystemCertificates\My\Certificates).PSChildName
```

## Upgrading from Version 2.1

Run the version 2.2 `Register-DcLdapsCertificateTask.ps1` on each domain controller with both 2.2 scripts in the same folder. This is required to update the installed copy of `Update-DcLdapsCertificate.ps1` and to correct the daily trigger. Specify the same parameters used originally, including `-TaskName`, `-KeepExisting`, and `-ExpirationWarningDays` if they were used.

Changes to be aware of:

- **First run failure.** `Update-DcLdapsCertificate.ps1` versions 2.0 and 2.1 fail with the error "A parameter cannot be found that matches parameter name 'Confirm'" on any domain controller where the event source is not already registered. This is fixed in version 2.2. No cleanup is required on domain controllers where the script failed.
- **Event source registration.** If the event source cannot be registered, the script now reports a warning and continues to update the certificate.
- **Expiration warning.** The default is now 14 days or 10 percent of the certificate's lifetime, whichever is less. Previously, a certificate with a lifetime of 14 days or less logged event 2005 and returned exit code 2 on every run. If you specified `-ExpirationWarningDays` only to avoid this, you can now omit it.
- **Daily trigger.** The task now runs between 3:00 AM and 4:00 AM local time all year. Previously, the run time shifted by one hour after a daylight saving time change.
- **Certificate names.** Certificates that have no subject are now identified by DNS name in the transcript and event log, rather than by a blank name.

## Upgrading from Version 2.0

Follow the instructions in [Upgrading from Version 2.1](#upgrading-from-version-21). In addition to the changes listed there, be aware of the following:

- **Expiration warning.** `Update-DcLdapsCertificate.ps1` now logs event 2005 and returns exit code 2 when the selected certificate expires soon. Add event 2005 to any monitoring, and use `-ExpirationWarningDays` to change the number of days.
- **Signature requirement.** Use `-RequireValidSignature` to prevent `Register-DcLdapsCertificateTask.ps1` from installing a script that does not have a valid signature.
- **Script version.** The version of `Update-DcLdapsCertificate.ps1` is now recorded in its transcript.

## Upgrading from Version 1.x

Run the version 2.2 `Register-DcLdapsCertificateTask.ps1` on each domain controller with both 2.2 scripts in the same folder. It replaces the existing task if the task name is the same. If you used a custom task name, specify it again with `-TaskName`.

Changes to be aware of:

- **No module dependency.** The ServiceCertStore module is no longer used and can be uninstalled if nothing else requires it.
- **Template name support.** Use `-TemplateName` instead of `-TemplateOid` if you prefer. Existing commands that name the `-TemplateOid` parameter continue to work.
- **Exit code 2.** `Update-DcLdapsCertificate.ps1` now returns exit code 2 when it completes with a problem. Update any monitoring that depends on the exit code.
- **Expiration warning.** `Update-DcLdapsCertificate.ps1` logs event 2005 and returns exit code 2 when the selected certificate expires within 14 days or 10 percent of its lifetime, whichever is less. Add event 2005 to any monitoring, and use `-ExpirationWarningDays` to change the number of days.
- **Certificate selection.** The most recently issued certificate is selected, rather than the one with the latest expiration date.
- **Additional triggers.** The task now runs at startup and daily as well as when a certificate is installed.
- **Script location.** The task runs a copy of `Update-DcLdapsCertificate.ps1` in `%ProgramFiles%\RMHCI\Scripts` rather than the original file.
- **Autoenrollment logging.** This is no longer enabled by default. Domain controllers where version 1.x enabled it are not changed.
- **Log folder permissions.** Access to `%ProgramData%\RMHCI` and its `PowerShell` subfolder is now restricted to SYSTEM and Administrators.

## Notes

- Both scripts support `-WhatIf` and `-Confirm`. A transcript is still written during a `-WhatIf` run, but no event log entries are created.
- `Update-DcLdapsCertificate.ps1` is safe to run at any time. If the selected certificate is already bound to the NTDS service store, it reports event 1001 and does not import it again.
- The scheduled task runs the installed copy of `Update-DcLdapsCertificate.ps1`. To deploy a new version of the script, run `Register-DcLdapsCertificateTask.ps1` again.
- Use the same LDAPS service name on every domain controller in the load balanced pool. Run `Register-DcLdapsCertificateTask.ps1` again if the service name or template changes.
- If revocation information cannot be reached, the script logs event 3000 and leaves the current certificate in place. The next startup or daily run tries again.
- Event 2002 means AD DS was still serving another certificate after repeated checks. If it continues after the next run, verify that the selected certificate is the only one in the NTDS service store. This event can be logged on every run when `-KeepExisting` is used.
- Event 2005 means the selected certificate expires soon and no newer certificate qualifies. Verify that autoenrollment is working, and check the event for a renewed certificate that was rejected.
- `-RequireValidSignature` accepts a signature from any publisher the domain controller trusts, and is checked only when the task is registered. To control which scripts can run, use App Control for Business.
- `Update-DcLdapsCertificate.ps1` compiles a small helper each time it runs to access the NTDS service store. If application control, such as App Control for Business (WDAC), is enforced, the policy must trust the certificate used to sign the script.
- Both scripts restrict access to `%ProgramData%\RMHCI` and its `PowerShell` subfolder to SYSTEM and Administrators. Any other scripts that write to these folders must run elevated.
- If clients also connect to individual domain controllers by name over LDAPS, the certificate must include the domain controller's own FQDN for those connections to validate. The scripts do not enforce this.

## Additional Resources

- [Building a Highly Available LDAPS Service for Active Directory](https://directaccess.richardhicks.com/2026/12/02/highly-available-ldaps-active-directory/)
- [Enable LDAP over SSL with a third-party certification authority](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/enable-ldap-over-ssl-3rd-certification-authority)
- [Richard M. Hicks Consulting Blog](https://directaccess.richardhicks.com/)
- [LDAPS GitHub Repository](https://github.com/richardhicks/ldaps/)

## License

Licensed under the MIT License. See [LICENSE](https://github.com/richardhicks/ldaps/blob/main/LICENSE) for details.

## Author

**Richard Hicks**  
Richard M. Hicks Consulting, Inc.  
[rich@richardhicks.com](mailto:rich@richardhicks.com)  
[https://www.richardhicks.com/](https://www.richardhicks.com/)
