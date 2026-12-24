<#

.SYNOPSIS
    Registers a scheduled task that runs Update-DcLdapsCertificate.ps1 when a new server authentication certificate is installed in the local machine certificate store, at startup, and daily, on a domain controller deployed behind a load balancer for highly available LDAP over TLS (LDAPS).

.DESCRIPTION
    This script is intended for domain controllers deployed behind a load balancer to provide a highly available LDAPS service. Clients connect to a single LDAPS service name (for example, ldaps.lab.richardhicks.net) that resolves to the load balancer's virtual IP address, so every domain controller in the pool must serve a certificate that includes that name in the subject alternative name. Run this script on each domain controller in the pool.

    Certificate autoenrollment places a new or renewed LDAPS certificate in the local machine personal store, but Active Directory Domain Services (AD DS) does not use it until it is copied to the NTDS service certificate store. This script registers a scheduled task that runs Update-DcLdapsCertificate.ps1 in response to the certificate installation event, so the NTDS store is updated as soon as autoenrollment completes.

    The task has three triggers:

    - Certificate installation. The task runs on event ID 1006 (a new certificate has been installed) in the Microsoft-Windows-CertificateServicesClient-Lifecycle-System/Operational log. Only machine certificates with the Server Authentication enhanced key usage are included. Event ID 1006 is logged for both new and renewed certificates. A one minute delay is applied so autoenrollment has finished writing the certificate and private key.
    - Startup. The task runs five minutes after the domain controller starts.
    - Daily. The task runs once a day between 3:00 AM and 4:00 AM local time.

    The startup and daily runs retry an update that was missed or failed, for example because a certificate revocation list was temporarily unreachable. They also bind a qualifying certificate that was already installed when the task was registered.

    The following actions are performed:

    - Verifies that the computer is a domain controller and that Update-DcLdapsCertificate.ps1 exists at the specified path. Also verifies that Update-DcLdapsCertificate.ps1 supports the requested parameters and does not depend on additional PowerShell modules, and, if a template name is specified, that the template exists in Active Directory.
    - Checks the signature of Update-DcLdapsCertificate.ps1. If it is not valid, the script reports a warning, or terminates without making changes if -RequireValidSignature is specified.
    - Ensures the Microsoft-Windows-CertificateServicesClient-Lifecycle-System/Operational event log is enabled. This log is the source of the certificate events and is enabled by default, but is re-enabled if it has been turned off.
    - If -EnableAutoEnrollmentLogging is specified, sets the AEEventLogLevel registry value to 0 so autoenrollment writes detailed events to the Application log. This does not affect the trigger but provides a record of each autoenrollment pass for troubleshooting.
    - Copies Update-DcLdapsCertificate.ps1 to %ProgramFiles%\RMHCI\Scripts, where only administrators can change it. The task runs this copy. To deploy a new version of Update-DcLdapsCertificate.ps1, run this script again.
    - Registers the scheduled task to run as SYSTEM with highest privileges, using Windows PowerShell to execute Update-DcLdapsCertificate.ps1 with the specified certificate template and LDAPS service name. Update-DcLdapsCertificate.ps1 writes its own transcript log with verbose output enabled by default, so no additional logging parameters are passed. An existing task with the same name is replaced.

    Because certificate installation events are also raised when a certificate is installed manually, the task can run in response to a manual installation of a qualifying certificate. Update-DcLdapsCertificate.ps1 is idempotent and only binds a certificate issued from the specified template that includes the LDAPS service name, so the certificate bound for LDAPS does not change unless the installed certificate qualifies.

    A transcript of each run, including -WhatIf runs, is written to %ProgramData%\RMHCI\PowerShell\Register-DcLdapsCertificateTask.log. The log file is overwritten on each run. To prevent the log from being tampered with, permissions on %ProgramData%\RMHCI and %ProgramData%\RMHCI\PowerShell are set on each run to allow access by SYSTEM and Administrators only. Other scripts that write to these folders must run elevated.

    All changes other than logging support -WhatIf and -Confirm. This script requires Administrator privileges and Windows PowerShell 5.1.

.PARAMETER TemplateName
    The name or display name of the certificate template used to issue the LDAPS certificate. The name is passed to Update-DcLdapsCertificate.ps1, which resolves it to the template OID each time the task runs. Requires Update-DcLdapsCertificate.ps1 version 2.0 or later. If the name contains any of the characters " \ % $ or begins with a dash, use TemplateOid instead. Use either TemplateName or TemplateOid, not both.

.PARAMETER TemplateOid
    The object identifier (OID) of the certificate template used to issue the LDAPS certificate. This value is passed to Update-DcLdapsCertificate.ps1 each time the task runs.

.PARAMETER LdapsServiceName
    The fully qualified DNS name clients use to connect to the load balanced LDAPS service, for example ldaps.lab.richardhicks.net. This value is passed to Update-DcLdapsCertificate.ps1 each time the task runs, and only certificates that include this name in the subject alternative name are bound. Including the domain controller's own fully qualified domain name is also recommended, but Update-DcLdapsCertificate.ps1 does not check for it.

.PARAMETER ScriptPath
    The path to Update-DcLdapsCertificate.ps1, or to the folder that contains it. The default is a file of that name in the same folder as this script. The file is copied to %ProgramFiles%\RMHCI\Scripts, so the original is not needed after the task is registered.

.PARAMETER TaskName
    The name of the scheduled task. The default is 'Update DC LDAPS Certificate'. The task is created in the root task folder, and an existing task with the same name is replaced.

.PARAMETER KeepExisting
    Passes -KeepExisting to Update-DcLdapsCertificate.ps1 so other certificates in the NTDS service store are not removed. AD DS may continue to serve one of the other certificates, in which case event 2002 is logged on every run until they are removed. Requires Update-DcLdapsCertificate.ps1 version 2.0 or later.

.PARAMETER ExpirationWarningDays
    Passes -ExpirationWarningDays to Update-DcLdapsCertificate.ps1, which reports a warning when the selected certificate expires within this number of days. Specify 0 to disable the warning. If this parameter is not specified, the default in Update-DcLdapsCertificate.ps1 is used, which in version 2.2 and later is 14 days or 10 percent of the certificate's lifetime, whichever is less. Requires Update-DcLdapsCertificate.ps1 version 2.1 or later.

.PARAMETER RequireValidSignature
    Terminates without making changes if Update-DcLdapsCertificate.ps1 does not have a valid signature. By default, only a warning is reported. A signature is valid if it was created by any publisher this computer trusts, not only the author of the script. The signature is checked when the task is registered, not each time the task runs.

.PARAMETER EnableAutoEnrollmentLogging
    Enables detailed autoenrollment logging in the Application log. This is a machine-wide setting that affects all certificate autoenrollment on the domain controller. It is not required for the scheduled task to work.

.INPUTS
    None.

.OUTPUTS
    None. The result is reported using Write-Information, and detailed progress using Write-Verbose.

.EXAMPLE
    .\Register-DcLdapsCertificateTask.ps1 -TemplateName 'LDAPS' -LdapsServiceName 'ldaps.lab.richardhicks.net'

    Registers the scheduled task using Update-DcLdapsCertificate.ps1 from the same folder as this script. Each time the task runs, only certificates issued from the specified template that include ldaps.lab.richardhicks.net in the subject alternative name are bound.

.EXAMPLE
    .\Register-DcLdapsCertificateTask.ps1 -TemplateName 'LDAPS' -LdapsServiceName 'ldaps.lab.richardhicks.net' -ScriptPath 'C:\Scripts\Update-DcLdapsCertificate.ps1' -Verbose

    Installs Update-DcLdapsCertificate.ps1 from C:\Scripts and registers the scheduled task, with detailed progress output.

.EXAMPLE
    .\Register-DcLdapsCertificateTask.ps1 -TemplateName 'LDAPS' -LdapsServiceName 'ldaps.lab.richardhicks.net' -WhatIf

    Shows the event log, script installation, and scheduled task changes that would be made without making them.

.EXAMPLE
    .\Register-DcLdapsCertificateTask.ps1 -TemplateOid '1.3.6.1.4.1.311.21.8.8722825.6961687.14830235.11733548.12561660.205.9081263.14230042' -LdapsServiceName 'ldaps.lab.richardhicks.net'

    Registers the scheduled task using the template OID instead of its name.

.EXAMPLE
    .\Register-DcLdapsCertificateTask.ps1 -TemplateName 'LDAPS' -LdapsServiceName 'ldaps.lab.richardhicks.net' -ExpirationWarningDays 7 -RequireValidSignature

    Registers the scheduled task only if Update-DcLdapsCertificate.ps1 has a valid signature. Each time the task runs, a warning is reported if the selected certificate expires within seven days.

.LINK
    https://github.com/richardhicks/ldaps/blob/master/Register-DcLdapsCertificateTask.ps1

.LINK
    https://github.com/richardhicks/ldaps/blob/master/Update-DcLdapsCertificate.ps1

.LINK
    https://www.richardhicks.com/

.NOTES
    Version:        2.2
    Creation Date:  September 21, 2026
    Last Updated:   December 23, 2026
    Author:         Richard Hicks
    Organization:   Richard M. Hicks Consulting, Inc.
    Contact:        rich@richardhicks.com
    Website:        https://www.richardhicks.com/

#>

#Requires -Version 5.1
#Requires -PSEdition Desktop
#Requires -RunAsAdministrator

[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'TemplateName')]
[OutputType([void])]

Param (

    # The excluded characters have special meaning in the task's command line or are expanded by Task Scheduler
    [Parameter(Mandatory, ParameterSetName = 'TemplateName', HelpMessage = 'Enter the name or display name of the certificate template used to issue the LDAPS certificate.')]
    [ValidatePattern('^(?![-\u2013-\u2015])[^"\\%$\x00-\x1F]+$')]
    [string]$TemplateName,

    [Parameter(Mandatory, ParameterSetName = 'TemplateOid', HelpMessage = 'Enter the OID of the certificate template used to issue the LDAPS certificate.')]
    [ValidatePattern('^\d+(\.\d+)+$')]
    [string]$TemplateOid,

    [Parameter(Mandatory, HelpMessage = 'Enter the fully qualified DNS name clients use to connect to the load balanced LDAPS service, for example ldaps.lab.richardhicks.net.')]
    [ValidatePattern('^(?=.{1,253}$)([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$')]
    [string]$LdapsServiceName,

    [ValidateNotNullOrEmpty()]
    [string]$ScriptPath = (Join-Path -Path $PSScriptRoot -ChildPath 'Update-DcLdapsCertificate.ps1'),

    [ValidatePattern('^[^\\/:*?"<>|\[\]]+$')]
    [string]$TaskName = 'Update DC LDAPS Certificate',

    [switch]$KeepExisting,

    [ValidateRange(0, 3650)]
    [int]$ExpirationWarningDays,

    [switch]$RequireValidSignature,

    [switch]$EnableAutoEnrollmentLogging

)

$ErrorActionPreference = 'Stop'

# Recorded in the transcript to identify which version of the script ran. Must match the version in the comment-based help.
$ScriptVersion = '2.2'

# Tests whether a certificate template with the specified name or display name exists in this domain controller's copy of Active Directory
Function Test-CertificateTemplate {

    [CmdletBinding()]
    [OutputType([bool])]

    Param (

        [Parameter(Mandatory)]
        [string]$Name

    )

    $RootDse = $null
    $SearchRoot = $null
    $Searcher = $null

    Try {

        $RootDse = New-Object -TypeName System.DirectoryServices.DirectoryEntry -ArgumentList 'LDAP://localhost/RootDSE'

        Try {

            $ConfigurationNamingContext = [string]$RootDse.psbase.Properties['configurationNamingContext'][0]

        }

        Catch {

            Throw "Unable to look up certificate template '$Name' because Active Directory is not available on this domain controller. No changes were made. Error: $($_.Exception.Message)"

        }

        $SearchRoot = New-Object -TypeName System.DirectoryServices.DirectoryEntry -ArgumentList "LDAP://localhost/CN=Certificate Templates,CN=Public Key Services,CN=Services,$ConfigurationNamingContext"

        # Escape characters that have special meaning in an LDAP filter. The backslash must be escaped first.
        $EscapedName = $Name.Replace('\', '\5c').Replace('*', '\2a').Replace('(', '\28').Replace(')', '\29')

        $Searcher = New-Object -TypeName System.DirectoryServices.DirectorySearcher -ArgumentList $SearchRoot
        $Searcher.Filter = "(&(objectClass=pKICertificateTemplate)(|(cn=$EscapedName)(displayName=$EscapedName)))"
        Return ($null -ne $Searcher.FindOne())

    }

    Finally {

        # PowerShell connects to the server when a method is called on a DirectoryEntry object. Using psbase avoids this, so cleanup cannot fail and hide the original error.
        If ($Searcher) { $Searcher.Dispose() }
        If ($SearchRoot) { $SearchRoot.psbase.Dispose() }
        If ($RootDse) { $RootDse.psbase.Dispose() }

    }

}

# Event log that records certificate lifecycle events. Event 1006 is raised when a new certificate is installed, including when a certificate is renewed.
$LifecycleLogName = 'Microsoft-Windows-CertificateServicesClient-Lifecycle-System/Operational'
$LifecycleProviderName = 'Microsoft-Windows-CertificateServicesClient-Lifecycle-System'

# OID of the Server Authentication enhanced key usage (szOID_PKIX_KP_SERVER_AUTH)
$ServerAuthEkuOid = '1.3.6.1.5.5.7.3.1'

# Registry location and value that control autoenrollment event logging. A value of 0 logs all autoenrollment events to the Application log.
$AutoEnrollmentKeyPath = 'HKLM:\SOFTWARE\Microsoft\Cryptography\AutoEnrollment'
$AutoEnrollmentLogValueName = 'AEEventLogLevel'

# Protected folder the update script is copied to. Only administrators can write to folders under Program Files.
$InstallPath = Join-Path -Path $env:ProgramFiles -ChildPath 'RMHCI\Scripts'
$InstalledScript = Join-Path -Path $InstallPath -ChildPath 'Update-DcLdapsCertificate.ps1'

# The task is registered in the root task folder
$TaskPath = '\'

# Delay between a certificate event and task start, in ISO 8601 duration format. Allows autoenrollment to finish writing the certificate and private key.
$EventDelay = 'PT1M'

# Delay after startup, in ISO 8601 duration format. Allows AD DS and the network to become available.
$StartupDelay = 'PT5M'

# Time of the daily run. A random delay of up to one hour is added so domain controllers in the pool do not all run at once.
$DailyTime = '3:00 AM'

# Transcript location
$LogRoot = Join-Path -Path $env:ProgramData -ChildPath 'RMHCI'
$LogPath = Join-Path -Path $LogRoot -ChildPath 'PowerShell'
$LogFile = Join-Path -Path $LogPath -ChildPath 'Register-DcLdapsCertificateTask.log'
$TranscriptStarted = $false

# The Finally block guarantees the transcript is stopped whether the script completes normally or terminates with an error
Try {

    # Create the log folders and restrict them to SYSTEM and Administrators. Folders under ProgramData otherwise inherit permissions that allow any user to create files, which could be used to redirect the log to another file. Logging ignores -WhatIf and -Confirm so every run is recorded.
    ForEach ($Folder in $LogRoot, $LogPath) {

        $FolderItem = New-Item -Path $Folder -ItemType Directory -Force -WhatIf:$false -Confirm:$false

        If ($FolderItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {

            Throw "Log folder '$Folder' is a reparse point. Remove it and run the script again. No changes were made."

        }

        $FolderAcl = New-Object -TypeName System.Security.AccessControl.DirectorySecurity
        $FolderAcl.SetSecurityDescriptorSddlForm('O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)', [System.Security.AccessControl.AccessControlSections]'Access, Owner')
        $FolderItem.SetAccessControl($FolderAcl)

    }

    # Delete any existing log rather than overwriting it. If the file is a link, this removes the link and not its target.
    If (Test-Path -LiteralPath $LogFile) {

        Remove-Item -LiteralPath $LogFile -Force -WhatIf:$false -Confirm:$false

    }

    [void](Start-Transcript -Path $LogFile -WhatIf:$false -Confirm:$false)
    $TranscriptStarted = $true
    Write-Verbose "Register-DcLdapsCertificateTask version $ScriptVersion starting."

    # The NTDS service certificate store is only meaningful on a domain controller (ProductType 2)
    If ((Get-CimInstance -ClassName Win32_OperatingSystem).ProductType -ne 2) {

        Throw 'This script must be run on a domain controller. No changes were made.'

    }

    # If a folder was specified, look for the update script in it
    If (Test-Path -LiteralPath $ScriptPath -PathType Container) {

        $ScriptPath = Join-Path -Path $ScriptPath -ChildPath 'Update-DcLdapsCertificate.ps1'

    }

    # Verify the update script exists before registering a task that depends on it. ProviderPath is used because Path can return a drive name that only exists in the current PowerShell session.
    If (-not (Test-Path -LiteralPath $ScriptPath -PathType Leaf)) {

        Throw "Update-DcLdapsCertificate.ps1 was not found at '$ScriptPath'. Specify the correct location using the -ScriptPath parameter. No changes were made."

    }

    $ScriptPath = (Resolve-Path -LiteralPath $ScriptPath).ProviderPath
    Write-Verbose "Using script '$ScriptPath'."

    # Verify the update script supports the parameters the task will use. An earlier version would fail before it could log the reason. The script is parsed, not run.
    $RequiredParameters = @($PSCmdlet.ParameterSetName, 'LdapsServiceName')

    If ($KeepExisting) {

        $RequiredParameters += 'KeepExisting'

    }

    If ($PSBoundParameters.ContainsKey('ExpirationWarningDays')) {

        $RequiredParameters += 'ExpirationWarningDays'

    }

    $ScriptAst = [System.Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$null, [ref]$null)
    $SupportedParameters = @($ScriptAst.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
    $MissingParameters = @($RequiredParameters | Where-Object { $SupportedParameters -notcontains $_ })

    If ($MissingParameters.Count -gt 0) {

        Throw "'$ScriptPath' does not support the following parameter(s): $($MissingParameters -join ', '). Use a later version of Update-DcLdapsCertificate.ps1. No changes were made."

    }

    # Versions of the update script earlier than 2.0 require a module that may not be available to SYSTEM
    If ($ScriptAst.ScriptRequirements.RequiredModules.Count -gt 0) {

        Throw "'$ScriptPath' requires the following module(s): $($ScriptAst.ScriptRequirements.RequiredModules.Name -join ', '). Use Update-DcLdapsCertificate.ps1 version 2.0 or later, which does not require any modules. No changes were made."

    }

    # The task bypasses execution policy, so an invalid signature does not prevent the script from running. Check it before any changes are made so a modified or unsigned script is noticed.
    $Signature = Get-AuthenticodeSignature -LiteralPath $ScriptPath

    If ($Signature.Status -eq 'Valid') {

        Write-Verbose "'$ScriptPath' has a valid signature from '$($Signature.SignerCertificate.Subject)'."

    }

    ElseIf ($RequireValidSignature) {

        Throw "'$ScriptPath' does not have a valid signature ($($Signature.Status)) and RequireValidSignature was specified. No changes were made."

    }

    Else {

        Write-Warning "'$ScriptPath' does not have a valid signature ($($Signature.Status))."

    }

    # Verify the template exists so a mistyped name is found now rather than when the task runs. The update script performs the full validation.
    If ($PSCmdlet.ParameterSetName -eq 'TemplateName') {

        If (-not (Test-CertificateTemplate -Name $TemplateName)) {

            Throw "Certificate template '$TemplateName' was not found in Active Directory. No changes were made."

        }

        Write-Verbose "Found certificate template '$TemplateName' in Active Directory."

    }

    # Ensure the certificate lifecycle event log is enabled. Certificate events cannot start the task if this log is disabled.
    $LogConfiguration = New-Object -TypeName System.Diagnostics.Eventing.Reader.EventLogConfiguration -ArgumentList $LifecycleLogName

    Try {

        If ($LogConfiguration.IsEnabled) {

            Write-Verbose "Event log '$LifecycleLogName' is enabled."

        }

        ElseIf ($PSCmdlet.ShouldProcess($LifecycleLogName, 'Enable event log')) {

            $LogConfiguration.IsEnabled = $true
            $LogConfiguration.SaveChanges()
            Write-Verbose "Event log '$LifecycleLogName' enabled."

        }

        ElseIf (-not $WhatIfPreference) {

            Throw "Event log '$LifecycleLogName' is disabled and was not enabled. The scheduled task was not registered."

        }

    }

    Finally {

        $LogConfiguration.Dispose()

    }

    # Log autoenrollment events to the Application log if requested
    If ($EnableAutoEnrollmentLogging) {

        $CurrentLogLevel = (Get-ItemProperty -Path $AutoEnrollmentKeyPath -Name $AutoEnrollmentLogValueName -ErrorAction SilentlyContinue).$AutoEnrollmentLogValueName

        If ($CurrentLogLevel -eq 0) {

            Write-Verbose "Autoenrollment event logging is already enabled ($AutoEnrollmentLogValueName = 0)."

        }

        ElseIf ($PSCmdlet.ShouldProcess("$AutoEnrollmentKeyPath\$AutoEnrollmentLogValueName", 'Set value to 0 to enable autoenrollment event logging')) {

            If (-not (Test-Path -Path $AutoEnrollmentKeyPath)) {

                [void](New-Item -Path $AutoEnrollmentKeyPath -Force -Confirm:$false)

            }

            Set-ItemProperty -Path $AutoEnrollmentKeyPath -Name $AutoEnrollmentLogValueName -Value 0 -Type DWord -Confirm:$false
            Write-Verbose "Autoenrollment event logging enabled ($AutoEnrollmentLogValueName = 0)."

        }

    }

    # Copy the update script to the protected folder. The task runs as SYSTEM, so it must not run a file that other users can change.
    If ($ScriptPath -eq $InstalledScript) {

        Write-Verbose "The update script is already located at '$InstalledScript'. No copy required."

    }

    ElseIf ($PSCmdlet.ShouldProcess($InstalledScript, "Install update script from '$ScriptPath'")) {

        [void](New-Item -Path $InstallPath -ItemType Directory -Force -Confirm:$false)

        # Copy to a temporary file in the protected folder first. An existing task runs the installed script, so it must not be replaced until the copy is known to be acceptable.
        $StagedScript = Join-Path -Path $InstallPath -ChildPath "Update-DcLdapsCertificate.$([guid]::NewGuid()).ps1"

        Try {

            Copy-Item -LiteralPath $ScriptPath -Destination $StagedScript -Force -Confirm:$false

            # The original could have changed after it was checked, so check the copy that will be installed
            If ($RequireValidSignature) {

                $StagedSignature = Get-AuthenticodeSignature -LiteralPath $StagedScript

                If ($StagedSignature.Status -ne 'Valid') {

                    Throw "The copy of '$ScriptPath' does not have a valid signature ($($StagedSignature.Status)) and RequireValidSignature was specified. The installed script was not replaced and the scheduled task was not registered."

                }

            }

            Move-Item -LiteralPath $StagedScript -Destination $InstalledScript -Force -Confirm:$false

        }

        Finally {

            If (Test-Path -LiteralPath $StagedScript) {

                Remove-Item -LiteralPath $StagedScript -Force -Confirm:$false

            }

        }

        Write-Verbose "Copied '$ScriptPath' to '$InstalledScript'."

    }

    ElseIf (-not $WhatIfPreference) {

        Throw "The update script was not copied to '$InstalledScript'. The scheduled task was not registered."

    }

    # Event subscription for the task trigger. Matches a new certificate in the machine store that includes the Server Authentication EKU. A renewal also raises event 1001 (a certificate has been replaced), which is not included because it would run the task a second time.
    $Subscription = @"
<QueryList>
  <Query Id="0" Path="$LifecycleLogName">
    <Select Path="$LifecycleLogName">*[System[Provider[@Name='$LifecycleProviderName'] and EventID=1006]] and *[UserData/CertNotificationData[@Context='Machine']/CertificateDetails/EKUs/EKU[@OID='$ServerAuthEkuOid']]</Select>
  </Query>
</QueryList>
"@

    # Build the event trigger. New-ScheduledTaskTrigger does not support event triggers, so the trigger is created directly from the Task Scheduler CIM class.
    $TriggerClass = Get-CimClass -ClassName MSFT_TaskEventTrigger -Namespace Root/Microsoft/Windows/TaskScheduler
    $EventTrigger = New-CimInstance -CimClass $TriggerClass -ClientOnly
    $EventTrigger.Subscription = $Subscription
    $EventTrigger.Delay = $EventDelay
    $EventTrigger.Enabled = $true

    # Startup and daily triggers retry an update that was missed or failed, for example because a CRL was unreachable or the server restarted before the task ran
    $StartupTrigger = New-ScheduledTaskTrigger -AtStartup
    $StartupTrigger.Delay = $StartupDelay
    $DailyTrigger = New-ScheduledTaskTrigger -Daily -At $DailyTime -RandomDelay (New-TimeSpan -Minutes 60)

    # New-ScheduledTaskTrigger saves the start time with a fixed UTC offset, so the task would run an hour early or late after a daylight saving time change. A start time without an offset is always local time.
    $DailyTrigger.StartBoundary = (Get-Date -Date $DailyTime).ToString('s')

    # Action: run the update script with Windows PowerShell, bypassing execution policy and hiding the window. The update script enables verbose output itself so its transcript is complete without any additional parameters.
    $PowerShellPath = Join-Path -Path $env:SystemRoot -ChildPath 'System32\WindowsPowerShell\v1.0\powershell.exe'

    If ($PSCmdlet.ParameterSetName -eq 'TemplateName') {

        $TemplateArgument = '-TemplateName "{0}"' -f $TemplateName
        $TemplateLabel = "'$TemplateName'"

    }

    Else {

        $TemplateArgument = "-TemplateOid $TemplateOid"
        $TemplateLabel = $TemplateOid

    }

    $Argument = '-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" {1} -LdapsServiceName {2}' -f $InstalledScript, $TemplateArgument, $LdapsServiceName

    If ($KeepExisting) {

        $Argument += ' -KeepExisting'

    }

    If ($PSBoundParameters.ContainsKey('ExpirationWarningDays')) {

        $Argument += " -ExpirationWarningDays $ExpirationWarningDays"

    }

    $Action = New-ScheduledTaskAction -Execute $PowerShellPath -Argument $Argument

    # Principal: run as SYSTEM with highest privileges. The NTDS service certificate store and the private key require this level of access.
    $Principal = New-ScheduledTaskPrincipal -UserId 'NT AUTHORITY\SYSTEM' -LogonType ServiceAccount -RunLevel Highest

    # Settings: a single instance at a time, with a time limit so a hung run cannot block later runs. A run requested while another is in progress is queued so a certificate installed during a run is not missed. A daily run missed while the server was off starts when it is next available.
    $Settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -MultipleInstances Queue -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries

    $Description = "Runs Update-DcLdapsCertificate.ps1 to bind the most recently issued certificate from template $TemplateLabel containing the LDAPS service name $LdapsServiceName to the NTDS service certificate store for load balanced LDAPS. Triggered by certificate lifecycle event 1006, at startup, and daily."

    # Register the task, replacing any existing task with the same name
    If ($PSCmdlet.ShouldProcess("Scheduled task '$TaskName'", 'Register task with event, startup, and daily triggers')) {

        $TaskParams = @{

            TaskName    = $TaskName
            TaskPath    = $TaskPath
            Description = $Description
            Action      = $Action
            Trigger     = $EventTrigger, $StartupTrigger, $DailyTrigger
            Principal   = $Principal
            Settings    = $Settings
            Force       = $true

        }

        [void](Register-ScheduledTask @TaskParams)

        # Confirm the registered task has exactly the expected triggers. If not, remove it so an incorrectly configured task is not left behind.
        $ExpectedTriggers = 'MSFT_TaskBootTrigger, MSFT_TaskDailyTrigger, MSFT_TaskEventTrigger'
        $RegisteredTask = Get-ScheduledTask -TaskName $TaskName -TaskPath $TaskPath
        $RegisteredTriggers = @($RegisteredTask.Triggers | ForEach-Object { $_.CimClass.CimClassName } | Sort-Object) -join ', '

        If ($RegisteredTriggers -ne $ExpectedTriggers) {

            Unregister-ScheduledTask -TaskName $TaskName -TaskPath $TaskPath -Confirm:$false
            Throw "Scheduled task '$TaskName' was removed because its triggers were not registered as expected. Expected: $ExpectedTriggers. Found: $RegisteredTriggers."

        }

        Write-Information "Scheduled task '$TaskName' was registered and runs '$InstalledScript' as SYSTEM." -InformationAction Continue

    }

    ElseIf (-not $WhatIfPreference) {

        Write-Warning "Scheduled task '$TaskName' was not registered."

    }

}

Catch {

    # Record the error in the transcript before it is stopped, then pass the original error to the caller
    Write-Warning "Register-DcLdapsCertificateTask failed at line $($_.InvocationInfo.ScriptLineNumber). $($_.Exception.Message)"
    Throw

}

Finally {

    # Stop the transcript only if this script started it. Stop-Transcript throws if the host already stopped transcribing, and that must not mask an error raised by the script itself.
    If ($TranscriptStarted) {

        Try {

            [void](Stop-Transcript)

        }

        Catch {

            Write-Verbose 'Transcript was not running.'

        }

    }

}

# SIG # Begin signature block
# MIIk7AYJKoZIhvcNAQcCoIIk3TCCJNkCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCCrBLL0RyHBDxjy
# F+j/Zi04lK9PuOPbt1fFstv9mU1azaCCH6YwggWNMIIEdaADAgECAhAOmxiO+dAt
# 5+/bUOIIQBhaMA0GCSqGSIb3DQEBDAUAMGUxCzAJBgNVBAYTAlVTMRUwEwYDVQQK
# EwxEaWdpQ2VydCBJbmMxGTAXBgNVBAsTEHd3dy5kaWdpY2VydC5jb20xJDAiBgNV
# BAMTG0RpZ2lDZXJ0IEFzc3VyZWQgSUQgUm9vdCBDQTAeFw0yMjA4MDEwMDAwMDBa
# Fw0zMTExMDkyMzU5NTlaMGIxCzAJBgNVBAYTAlVTMRUwEwYDVQQKEwxEaWdpQ2Vy
# dCBJbmMxGTAXBgNVBAsTEHd3dy5kaWdpY2VydC5jb20xITAfBgNVBAMTGERpZ2lD
# ZXJ0IFRydXN0ZWQgUm9vdCBHNDCCAiIwDQYJKoZIhvcNAQEBBQADggIPADCCAgoC
# ggIBAL/mkHNo3rvkXUo8MCIwaTPswqclLskhPfKK2FnC4SmnPVirdprNrnsbhA3E
# MB/zG6Q4FutWxpdtHauyefLKEdLkX9YFPFIPUh/GnhWlfr6fqVcWWVVyr2iTcMKy
# unWZanMylNEQRBAu34LzB4TmdDttceItDBvuINXJIB1jKS3O7F5OyJP4IWGbNOsF
# xl7sWxq868nPzaw0QF+xembud8hIqGZXV59UWI4MK7dPpzDZVu7Ke13jrclPXuU1
# 5zHL2pNe3I6PgNq2kZhAkHnDeMe2scS1ahg4AxCN2NQ3pC4FfYj1gj4QkXCrVYJB
# MtfbBHMqbpEBfCFM1LyuGwN1XXhm2ToxRJozQL8I11pJpMLmqaBn3aQnvKFPObUR
# WBf3JFxGj2T3wWmIdph2PVldQnaHiZdpekjw4KISG2aadMreSx7nDmOu5tTvkpI6
# nj3cAORFJYm2mkQZK37AlLTSYW3rM9nF30sEAMx9HJXDj/chsrIRt7t/8tWMcCxB
# YKqxYxhElRp2Yn72gLD76GSmM9GJB+G9t+ZDpBi4pncB4Q+UDCEdslQpJYls5Q5S
# UUd0viastkF13nqsX40/ybzTQRESW+UQUOsxxcpyFiIJ33xMdT9j7CFfxCBRa2+x
# q4aLT8LWRV+dIPyhHsXAj6KxfgommfXkaS+YHS312amyHeUbAgMBAAGjggE6MIIB
# NjAPBgNVHRMBAf8EBTADAQH/MB0GA1UdDgQWBBTs1+OC0nFdZEzfLmc/57qYrhwP
# TzAfBgNVHSMEGDAWgBRF66Kv9JLLgjEtUYunpyGd823IDzAOBgNVHQ8BAf8EBAMC
# AYYweQYIKwYBBQUHAQEEbTBrMCQGCCsGAQUFBzABhhhodHRwOi8vb2NzcC5kaWdp
# Y2VydC5jb20wQwYIKwYBBQUHMAKGN2h0dHA6Ly9jYWNlcnRzLmRpZ2ljZXJ0LmNv
# bS9EaWdpQ2VydEFzc3VyZWRJRFJvb3RDQS5jcnQwRQYDVR0fBD4wPDA6oDigNoY0
# aHR0cDovL2NybDMuZGlnaWNlcnQuY29tL0RpZ2lDZXJ0QXNzdXJlZElEUm9vdENB
# LmNybDARBgNVHSAECjAIMAYGBFUdIAAwDQYJKoZIhvcNAQEMBQADggEBAHCgv0Nc
# Vec4X6CjdBs9thbX979XB72arKGHLOyFXqkauyL4hxppVCLtpIh3bb0aFPQTSnov
# Lbc47/T/gLn4offyct4kvFIDyE7QKt76LVbP+fT3rDB6mouyXtTP0UNEm0Mh65Zy
# oUi0mcudT6cGAxN3J0TU53/oWajwvy8LpunyNDzs9wPHh6jSTEAZNUZqaVSwuKFW
# juyk1T3osdz9HNj0d1pcVIxv76FQPfx2CWiEn2/K2yCNNWAcAgPLILCsWKAOQGPF
# mCLBsln1VWvPJ6tsds5vIy30fnFqI2si/xK4VC0nftg62fC2h5b9W9FcrBjDTZ9z
# twGpn1eqXijiuZQwggW0MIIDnKADAgECAhAOxitIKuZQm69NGxw+uiH/MA0GCSqG
# SIb3DQEBDAUAMGkxCzAJBgNVBAYTAlVTMRcwFQYDVQQKEw5EaWdpQ2VydCwgSW5j
# LjFBMD8GA1UEAxM4RGlnaUNlcnQgVHJ1c3RlZCBHNCBDb2RlIFNpZ25pbmcgUlNB
# NDA5NiBTSEEzODQgMjAyMSBDQTEwHhcNMjYwNTE2MDAwMDAwWhcNMjcwODE3MjM1
# OTU5WjCBhjELMAkGA1UEBhMCVVMxEzARBgNVBAgTCkNhbGlmb3JuaWExFjAUBgNV
# BAcTDU1pc3Npb24gVmllam8xJDAiBgNVBAoTG1JpY2hhcmQgTS4gSGlja3MgQ29u
# c3VsdGluZzEkMCIGA1UEAxMbUmljaGFyZCBNLiBIaWNrcyBDb25zdWx0aW5nMFkw
# EwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEOooTPiege6mCA4AriPO+Xh3mymiiZ+3k
# kn31uJifB2ojzzfY7VkAVKhgj+rcVBnofnj2b8OhvAJ4YaQ2Iwuc6aOCAgMwggH/
# MB8GA1UdIwQYMBaAFGg34Ou2O/hfEYb7/mF7CIhl9E5CMB0GA1UdDgQWBBQJvGhl
# Ahwi6UKROatrFKBmPLmd5TA+BgNVHSAENzA1MDMGBmeBDAEEATApMCcGCCsGAQUF
# BwIBFhtodHRwOi8vd3d3LmRpZ2ljZXJ0LmNvbS9DUFMwDgYDVR0PAQH/BAQDAgeA
# MBMGA1UdJQQMMAoGCCsGAQUFBwMDMIG1BgNVHR8Ega0wgaowU6BRoE+GTWh0dHA6
# Ly9jcmwzLmRpZ2ljZXJ0LmNvbS9EaWdpQ2VydFRydXN0ZWRHNENvZGVTaWduaW5n
# UlNBNDA5NlNIQTM4NDIwMjFDQTEuY3JsMFOgUaBPhk1odHRwOi8vY3JsNC5kaWdp
# Y2VydC5jb20vRGlnaUNlcnRUcnVzdGVkRzRDb2RlU2lnbmluZ1JTQTQwOTZTSEEz
# ODQyMDIxQ0ExLmNybDCBlAYIKwYBBQUHAQEEgYcwgYQwJAYIKwYBBQUHMAGGGGh0
# dHA6Ly9vY3NwLmRpZ2ljZXJ0LmNvbTBcBggrBgEFBQcwAoZQaHR0cDovL2NhY2Vy
# dHMuZGlnaWNlcnQuY29tL0RpZ2lDZXJ0VHJ1c3RlZEc0Q29kZVNpZ25pbmdSU0E0
# MDk2U0hBMzg0MjAyMUNBMS5jcnQwCQYDVR0TBAIwADANBgkqhkiG9w0BAQwFAAOC
# AgEAbaKnnRcJAMHjuWSc2PG/QhJ0jj4hQVwJIbddYDJNxPmD0cxuuorSiR9gX2nl
# ajqNI9N7Kl+FB3oheRTGh/wp4JgZMpCq0qS0zGJ/N6Js+HmVtbkFaPyYxJMXbIWq
# p9zKkoXtSXkpR6nGZnzYkn3EBcRlu4R6hIJHzM/C2PUztH/Hd4fGIryyD69iHvKx
# zotYdlHHY6+X1ACaQnuCz3TLxs3/CDKhPUXesKcISnXHmm4uCwyVdtGyl7wPuZVk
# +rfCIOeWn+XG5J7L8xwhXCPSJ5fKJ5m8/H5cICLR0I7hI4SUiybE1nG5CZ1hKhbW
# abSfNer1dHH/vSYi80YGXCej/88vZeCGQ9/rrjugsg0yN7WCPqNKjEMTYGWkrt37
# lp4cJqULS+alUbL6x1HBdoBStDE2CFmPivL7cCCtnudqCA6b3XB416/FlRo8t4Lw
# Dc2ty+RDKirWM84Zj3ANTVs5fi43rxClBQwngGdqi5TjriKHGTkEKYRIFTViy6Ie
# JDIboOkCFJU5vM7Curvh4rQnw+aM4CyjwnDwnzwcKQVZC3Iy1T4h/FvmpSgu5ouM
# wjdzaR3cSh4OPDRrfBl1YIOoZEOHcshCaHDC46t8+UyAf70BMlrB7Nj84ORTuKTi
# IlU062VzGeREc1KHJqp/S3/NtArpVUVQEgibRxQ99KJCOV8wggawMIIEmKADAgEC
# AhAIrUCyYNKcTJ9ezam9k67ZMA0GCSqGSIb3DQEBDAUAMGIxCzAJBgNVBAYTAlVT
# MRUwEwYDVQQKEwxEaWdpQ2VydCBJbmMxGTAXBgNVBAsTEHd3dy5kaWdpY2VydC5j
# b20xITAfBgNVBAMTGERpZ2lDZXJ0IFRydXN0ZWQgUm9vdCBHNDAeFw0yMTA0Mjkw
# MDAwMDBaFw0zNjA0MjgyMzU5NTlaMGkxCzAJBgNVBAYTAlVTMRcwFQYDVQQKEw5E
# aWdpQ2VydCwgSW5jLjFBMD8GA1UEAxM4RGlnaUNlcnQgVHJ1c3RlZCBHNCBDb2Rl
# IFNpZ25pbmcgUlNBNDA5NiBTSEEzODQgMjAyMSBDQTEwggIiMA0GCSqGSIb3DQEB
# AQUAA4ICDwAwggIKAoICAQDVtC9C0CiteLdd1TlZG7GIQvUzjOs9gZdwxbvEhSYw
# n6SOaNhc9es0JAfhS0/TeEP0F9ce2vnS1WcaUk8OoVf8iJnBkcyBAz5NcCRks43i
# CH00fUyAVxJrQ5qZ8sU7H/Lvy0daE6ZMswEgJfMQ04uy+wjwiuCdCcBlp/qYgEk1
# hz1RGeiQIXhFLqGfLOEYwhrMxe6TSXBCMo/7xuoc82VokaJNTIIRSFJo3hC9FFdd
# 6BgTZcV/sk+FLEikVoQ11vkunKoAFdE3/hoGlMJ8yOobMubKwvSnowMOdKWvObar
# YBLj6Na59zHh3K3kGKDYwSNHR7OhD26jq22YBoMbt2pnLdK9RBqSEIGPsDsJ18eb
# MlrC/2pgVItJwZPt4bRc4G/rJvmM1bL5OBDm6s6R9b7T+2+TYTRcvJNFKIM2KmYo
# X7BzzosmJQayg9Rc9hUZTO1i4F4z8ujo7AqnsAMrkbI2eb73rQgedaZlzLvjSFDz
# d5Ea/ttQokbIYViY9XwCFjyDKK05huzUtw1T0PhH5nUwjewwk3YUpltLXXRhTT8S
# kXbev1jLchApQfDVxW0mdmgRQRNYmtwmKwH0iU1Z23jPgUo+QEdfyYFQc4UQIyFZ
# YIpkVMHMIRroOBl8ZhzNeDhFMJlP/2NPTLuqDQhTQXxYPUez+rbsjDIJAsxsPAxW
# EQIDAQABo4IBWTCCAVUwEgYDVR0TAQH/BAgwBgEB/wIBADAdBgNVHQ4EFgQUaDfg
# 67Y7+F8Rhvv+YXsIiGX0TkIwHwYDVR0jBBgwFoAU7NfjgtJxXWRM3y5nP+e6mK4c
# D08wDgYDVR0PAQH/BAQDAgGGMBMGA1UdJQQMMAoGCCsGAQUFBwMDMHcGCCsGAQUF
# BwEBBGswaTAkBggrBgEFBQcwAYYYaHR0cDovL29jc3AuZGlnaWNlcnQuY29tMEEG
# CCsGAQUFBzAChjVodHRwOi8vY2FjZXJ0cy5kaWdpY2VydC5jb20vRGlnaUNlcnRU
# cnVzdGVkUm9vdEc0LmNydDBDBgNVHR8EPDA6MDigNqA0hjJodHRwOi8vY3JsMy5k
# aWdpY2VydC5jb20vRGlnaUNlcnRUcnVzdGVkUm9vdEc0LmNybDAcBgNVHSAEFTAT
# MAcGBWeBDAEDMAgGBmeBDAEEATANBgkqhkiG9w0BAQwFAAOCAgEAOiNEPY0Idu6P
# vDqZ01bgAhql+Eg08yy25nRm95RysQDKr2wwJxMSnpBEn0v9nqN8JtU3vDpdSG2V
# 1T9J9Ce7FoFFUP2cvbaF4HZ+N3HLIvdaqpDP9ZNq4+sg0dVQeYiaiorBtr2hSBh+
# 3NiAGhEZGM1hmYFW9snjdufE5BtfQ/g+lP92OT2e1JnPSt0o618moZVYSNUa/tcn
# P/2Q0XaG3RywYFzzDaju4ImhvTnhOE7abrs2nfvlIVNaw8rpavGiPttDuDPITzgU
# kpn13c5UbdldAhQfQDN8A+KVssIhdXNSy0bYxDQcoqVLjc1vdjcshT8azibpGL6Q
# B7BDf5WIIIJw8MzK7/0pNVwfiThV9zeKiwmhywvpMRr/LhlcOXHhvpynCgbWJme3
# kuZOX956rEnPLqR0kq3bPKSchh/jwVYbKyP/j7XqiHtwa+aguv06P0WmxOgWkVKL
# QcBIhEuWTatEQOON8BUozu3xGFYHKi8QxAwIZDwzj64ojDzLj4gLDb879M4ee47v
# tevLt/B3E+bnKD+sEq6lLyJsQfmCXBVmzGwOysWGw/YmMwwHS6DTBwJqakAwSEs0
# qFEgu60bhQjiWQ1tygVQK+pKHJ6l/aCnHwZ05/LWUpD9r4VIIflXO7ScA+2GRfS0
# YW6/aOImYIbqyK+p/pQd52MbOoZWeE4wgga0MIIEnKADAgECAhANx6xXBf8hmS5A
# QyIMOkmGMA0GCSqGSIb3DQEBCwUAMGIxCzAJBgNVBAYTAlVTMRUwEwYDVQQKEwxE
# aWdpQ2VydCBJbmMxGTAXBgNVBAsTEHd3dy5kaWdpY2VydC5jb20xITAfBgNVBAMT
# GERpZ2lDZXJ0IFRydXN0ZWQgUm9vdCBHNDAeFw0yNTA1MDcwMDAwMDBaFw0zODAx
# MTQyMzU5NTlaMGkxCzAJBgNVBAYTAlVTMRcwFQYDVQQKEw5EaWdpQ2VydCwgSW5j
# LjFBMD8GA1UEAxM4RGlnaUNlcnQgVHJ1c3RlZCBHNCBUaW1lU3RhbXBpbmcgUlNB
# NDA5NiBTSEEyNTYgMjAyNSBDQTEwggIiMA0GCSqGSIb3DQEBAQUAA4ICDwAwggIK
# AoICAQC0eDHTCphBcr48RsAcrHXbo0ZodLRRF51NrY0NlLWZloMsVO1DahGPNRcy
# bEKq+RuwOnPhof6pvF4uGjwjqNjfEvUi6wuim5bap+0lgloM2zX4kftn5B1IpYzT
# qpyFQ/4Bt0mAxAHeHYNnQxqXmRinvuNgxVBdJkf77S2uPoCj7GH8BLuxBG5AvftB
# dsOECS1UkxBvMgEdgkFiDNYiOTx4OtiFcMSkqTtF2hfQz3zQSku2Ws3IfDReb6e3
# mmdglTcaarps0wjUjsZvkgFkriK9tUKJm/s80FiocSk1VYLZlDwFt+cVFBURJg6z
# MUjZa/zbCclF83bRVFLeGkuAhHiGPMvSGmhgaTzVyhYn4p0+8y9oHRaQT/aofEnS
# 5xLrfxnGpTXiUOeSLsJygoLPp66bkDX1ZlAeSpQl92QOMeRxykvq6gbylsXQskBB
# BnGy3tW/AMOMCZIVNSaz7BX8VtYGqLt9MmeOreGPRdtBx3yGOP+rx3rKWDEJlIqL
# XvJWnY0v5ydPpOjL6s36czwzsucuoKs7Yk/ehb//Wx+5kMqIMRvUBDx6z1ev+7ps
# NOdgJMoiwOrUG2ZdSoQbU2rMkpLiQ6bGRinZbI4OLu9BMIFm1UUl9VnePs6BaaeE
# WvjJSjNm2qA+sdFUeEY0qVjPKOWug/G6X5uAiynM7Bu2ayBjUwIDAQABo4IBXTCC
# AVkwEgYDVR0TAQH/BAgwBgEB/wIBADAdBgNVHQ4EFgQU729TSunkBnx6yuKQVvYv
# 1Ensy04wHwYDVR0jBBgwFoAU7NfjgtJxXWRM3y5nP+e6mK4cD08wDgYDVR0PAQH/
# BAQDAgGGMBMGA1UdJQQMMAoGCCsGAQUFBwMIMHcGCCsGAQUFBwEBBGswaTAkBggr
# BgEFBQcwAYYYaHR0cDovL29jc3AuZGlnaWNlcnQuY29tMEEGCCsGAQUFBzAChjVo
# dHRwOi8vY2FjZXJ0cy5kaWdpY2VydC5jb20vRGlnaUNlcnRUcnVzdGVkUm9vdEc0
# LmNydDBDBgNVHR8EPDA6MDigNqA0hjJodHRwOi8vY3JsMy5kaWdpY2VydC5jb20v
# RGlnaUNlcnRUcnVzdGVkUm9vdEc0LmNybDAgBgNVHSAEGTAXMAgGBmeBDAEEAjAL
# BglghkgBhv1sBwEwDQYJKoZIhvcNAQELBQADggIBABfO+xaAHP4HPRF2cTC9vgvI
# tTSmf83Qh8WIGjB/T8ObXAZz8OjuhUxjaaFdleMM0lBryPTQM2qEJPe36zwbSI/m
# S83afsl3YTj+IQhQE7jU/kXjjytJgnn0hvrV6hqWGd3rLAUt6vJy9lMDPjTLxLgX
# f9r5nWMQwr8Myb9rEVKChHyfpzee5kH0F8HABBgr0UdqirZ7bowe9Vj2AIMD8liy
# rukZ2iA/wdG2th9y1IsA0QF8dTXqvcnTmpfeQh35k5zOCPmSNq1UH410ANVko43+
# Cdmu4y81hjajV/gxdEkMx1NKU4uHQcKfZxAvBAKqMVuqte69M9J6A47OvgRaPs+2
# ykgcGV00TYr2Lr3ty9qIijanrUR3anzEwlvzZiiyfTPjLbnFRsjsYg39OlV8cipD
# oq7+qNNjqFzeGxcytL5TTLL4ZaoBdqbhOhZ3ZRDUphPvSRmMThi0vw9vODRzW6Ax
# nJll38F0cuJG7uEBYTptMSbhdhGQDpOXgpIUsWTjd6xpR6oaQf/DJbg3s6KCLPAl
# Z66RzIg9sC+NJpud/v4+7RWsWCiKi9EOLLHfMR2ZyJ/+xhCx9yHbxtl5TPau1j/1
# MIDpMPx0LckTetiSuEtQvLsNz3Qbp7wGWqbIiOWCnb5WqxL3/BAPvIXKUjPSxyZs
# q8WhbaM2tszWkPZPubdcMIIG7TCCBNWgAwIBAgIQCE/cM09+RU7bww+P+ZIYNTAN
# BgkqhkiG9w0BAQsFADBpMQswCQYDVQQGEwJVUzEXMBUGA1UEChMORGlnaUNlcnQs
# IEluYy4xQTA/BgNVBAMTOERpZ2lDZXJ0IFRydXN0ZWQgRzQgVGltZVN0YW1waW5n
# IFJTQTQwOTYgU0hBMjU2IDIwMjUgQ0ExMB4XDTI2MDgwNTAwMDAwMFoXDTM3MTEw
# NDIzNTk1OVowYzELMAkGA1UEBhMCVVMxFzAVBgNVBAoTDkRpZ2lDZXJ0LCBJbmMu
# MTswOQYDVQQDEzJEaWdpQ2VydCBTSEEyNTYgUlNBNDA5NiBUaW1lc3RhbXAgUmVz
# cG9uZGVyIDIwMjYgMTCCAiIwDQYJKoZIhvcNAQEBBQADggIPADCCAgoCggIBALZ7
# pvLJ/s1K+NSbTGWz/TjGMPh8CQ6RucZCLv5anHzWJjF/NWJrFIhy24fcpKXlgRik
# y4WAawDfU3YP0BMxt9l3Dm5oCG5Z69AqEN1kgHg2epx+l+lZBcmJCcN0ASURML5u
# FIS80sZsDwO3BSkUxDjLJhBI+qiZP3aixAC/qEGLjsBNlLol9VZ7pfGEXiMlneJI
# C5/YKuizVzNFKZZEeoy/0B8Zm+nzKBgSWG52lCO1w+nCg6XpCtklTJXeIg283hw7
# TmmsZXR+SMbjbrEOvZ3fP2VxIgeR28Y90ZStd3F9VuA5RVynb/whITPAo9b75Zr4
# Ta6Mj3URm26QZYMn/FnbuTegcoRcFEZ9FOqM5T6MTdtr/n74lIT/ug0eeOzmZ6QT
# Fg33otX+bFRsIolvykE1jive4PuESaT8zzVeFWDAMDtozNgLctkGD1ZjkEyZtJrL
# l5ya0m5doH/ScpaZCZVl6pNUOCybMc/kxC6EAmSJY24L0yYKD1Nkddsnb/ItVKi/
# 2nXpQNMu1PT5prW83vV8d67WowuUs0HdY4H8AMLGvdL/WHEj3ZnqMqAQQP9u3Ai9
# t+5eQ02GDwy0ODjdzi0xlp70W+ow63/0++YDEX1M0iwgUHwbrJvfpklkZQvw3+kv
# 3vUPItdwroczk9icflf55W1zOEKAcJVAIXpcMCU9AgMBAAGjggGVMIIBkTAMBgNV
# HRMBAf8EAjAAMB0GA1UdDgQWBBQUyWOKMC7USvtulPPm40B+9ezN4jAfBgNVHSME
# GDAWgBTvb1NK6eQGfHrK4pBW9i/USezLTjAOBgNVHQ8BAf8EBAMCB4AwFgYDVR0l
# AQH/BAwwCgYIKwYBBQUHAwgwgZUGCCsGAQUFBwEBBIGIMIGFMCQGCCsGAQUFBzAB
# hhhodHRwOi8vb2NzcC5kaWdpY2VydC5jb20wXQYIKwYBBQUHMAKGUWh0dHA6Ly9j
# YWNlcnRzLmRpZ2ljZXJ0LmNvbS9EaWdpQ2VydFRydXN0ZWRHNFRpbWVTdGFtcGlu
# Z1JTQTQwOTZTSEEyNTYyMDI1Q0ExLmNydDBfBgNVHR8EWDBWMFSgUqBQhk5odHRw
# Oi8vY3JsMy5kaWdpY2VydC5jb20vRGlnaUNlcnRUcnVzdGVkRzRUaW1lU3RhbXBp
# bmdSU0E0MDk2U0hBMjU2MjAyNUNBMS5jcmwwIAYDVR0gBBkwFzAIBgZngQwBBAIw
# CwYJYIZIAYb9bAcBMA0GCSqGSIb3DQEBCwUAA4ICAQCNxTphHp1SCt+ZrAmAfn0o
# QLFr0mLywSLaDXQIENoyKqxrFbJblzCVP/pkXmwXOdrOpWygLzlT12os5ipDCy35
# RBCg2UMeApEtrfGhz45F4Wt4WGdNdIbRWt3YTYJmpR+b7lr4d7Uwn+H600u4D7Rn
# OGf8Wj4UNgAdZkfHhHv1mx9EVh71SJelcEN/oORSjXzdjfw1iZH9d8Nh/thn6hH2
# 3d+VsPAr6GAYyzSA02nXD1nYLI7Ijmiv+xLCiYC41DSFYL3GhTiy0PxpawPtGRya
# BVGzq+UiTfM8pD7KVyF5aQyWP4KhVGUUTnmm/RlYJoW3TiXA/+t0YcT2oRVBm3JE
# TjajHug2AL+v5jhtKVnd3D0rbHXEu27o+Q8p4sEWPMqKDB+qbceb6T/6WcwTwXmQ
# 9lOCLLYcsQeSWmvKqzpAec9etE14jOQAzLKWdE3w/TCaKtLRaRT7LCkRYVnhA2D7
# 3FLje1O5b3HR5eHs0NzU/+xX7NbEdcofy0W3Wdwd1XOqtlpg/JgwtKfZM5dqO94l
# bUveOiJBI+xZEbGRsMNbXmMREUTgu+Oca7Y73MPWcslIx2VhkSKSXjDbD6rgg39H
# 5Mh7QfieAIjWagkJNt68Yfim6cjEzVSiLSeZfdkr5dtFPTW6jATlWJdYeeDRGCya
# tf8R1hSjzSvdN8yWQPT9gzGCBJwwggSYAgEBMH0waTELMAkGA1UEBhMCVVMxFzAV
# BgNVBAoTDkRpZ2lDZXJ0LCBJbmMuMUEwPwYDVQQDEzhEaWdpQ2VydCBUcnVzdGVk
# IEc0IENvZGUgU2lnbmluZyBSU0E0MDk2IFNIQTM4NCAyMDIxIENBMQIQDsYrSCrm
# UJuvTRscProh/zANBglghkgBZQMEAgEFAKCBhDAYBgorBgEEAYI3AgEMMQowCKAC
# gAChAoAAMBkGCSqGSIb3DQEJAzEMBgorBgEEAYI3AgEEMBwGCisGAQQBgjcCAQsx
# DjAMBgorBgEEAYI3AgEVMC8GCSqGSIb3DQEJBDEiBCCU6KY0Yhbem26LDPapIVmv
# ck/Fkaz1PXmBjcSBsXqSFzALBgcqhkjOPQIBBQAERzBFAiEA9Wmo1Zk61DpoEIZ9
# e/JPEA44mIm0MAqwba53LpnmjEUCIBjpkWCPBvXV9rBN1Y0Wcejs7BghtDUs6k9V
# z6uen3LXoYIDJjCCAyIGCSqGSIb3DQEJBjGCAxMwggMPAgEBMH0waTELMAkGA1UE
# BhMCVVMxFzAVBgNVBAoTDkRpZ2lDZXJ0LCBJbmMuMUEwPwYDVQQDEzhEaWdpQ2Vy
# dCBUcnVzdGVkIEc0IFRpbWVTdGFtcGluZyBSU0E0MDk2IFNIQTI1NiAyMDI1IENB
# MQIQCE/cM09+RU7bww+P+ZIYNTANBglghkgBZQMEAgEFAKBpMBgGCSqGSIb3DQEJ
# AzELBgkqhkiG9w0BBwEwHAYJKoZIhvcNAQkFMQ8XDTI2MTIyNDAwMjQzMVowLwYJ
# KoZIhvcNAQkEMSIEIAZojOJd/HwMfGgB+f/J+4GYztR5qm3tfBMHeGpn/05JMA0G
# CSqGSIb3DQEBAQUABIICAB9ylt9POUMHJm4Y09oQISs7jrCTrgUgO7nQ1ilTsLQW
# /iFSNS05mg7x9xG4aort0v7rdX4YC5ZDBM0WucQyYsJgkCvlYdvWB5EpcU75L6gP
# caDJRqHBCqoyrkY3oQcYPg1UIHLv757Z24RqquZjCd3jrsevnQc33iAvDevTYLnG
# L4UPbyG3yvaaB6lA79kyTi3QpqiAflG7MQv7z2nLey6UcRyecKTLlXrSPtBOTB30
# wWjy9/H2V44ZVCnQWPYCa43zIdLYok4bAD/XuZSl8rVyAhuuhG3b4CUNJaycglE3
# bJFH6zERx7z/GvI1Xvj+TLqtJDyphFVOGMeMMkD+JTTV0NV0EcgRS1ZlrIsilE8E
# nKcJfleiowYvzTgAVLRKhBTyMRygNXVCW+3y3W1IsFK2XP2G/fNdOueM4ibS0Rke
# 8UmkbH02kUL+uwiezeO0iFI5KHtjjbeAbCYH3Hrn4g/h423eX3l1ehE5OpP8whvE
# 1McEDfS1bWlZlHLzTlljfpykseD9yLBX25qkclLxgzNkr6ahqVFoyEr68yfDAAJ+
# SBwHP6NVbGF4XoE049l4yBLoovXz2jCpN/LCWPJYNVHGxsJy00bI5uJ6ZzYKspsA
# Yt74mBfeoimtKNdrUQvcG2S4FIPpZDeAxD8kh0xYi3kO589WlZcxoz/HeaFoF1Ul
# SIG # End signature block
