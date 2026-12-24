<#

.SYNOPSIS
    Binds the newest valid certificate issued from a specified certificate template and containing the LDAPS service name to the NTDS service certificate store on a domain controller deployed behind a load balancer for highly available LDAP over TLS (LDAPS).

.DESCRIPTION
    This script is intended for domain controllers deployed behind a load balancer to provide a highly available LDAPS service. Clients connect to a single LDAPS service name (for example, ldaps.lab.richardhicks.net) that resolves to the load balancer's virtual IP address, and the load balancer distributes connections across the domain controllers in the pool. For clients to validate the connection, every domain controller in the pool must serve a certificate that includes the LDAPS service name in the subject alternative name. Including the domain controller's own fully qualified domain name is also recommended. Microsoft lists it as a requirement for LDAPS certificates, and clients that connect directly to a domain controller by name need it. This script does not check for that name.

    Active Directory Domain Services (AD DS) preferentially uses certificates in the NTDS service's personal certificate store for LDAPS. Certificates enrolled or renewed through autoenrollment land in the local machine personal store, not the NTDS store, so they are not used for LDAPS until they are copied there. This script automates that step so LDAPS certificates can be renewed without manual intervention.

    The following actions are performed:

    - If a template name is specified, looks up the template in Active Directory and resolves it to its object identifier (OID). The lookup is performed on each run.
    - Searches the local machine personal certificate store for certificates issued from the specified template. Only certificates that are time valid, have an associated private key, include the Server Authentication enhanced key usage, contain the LDAPS service name in the subject alternative name, and pass chain validation, including an online revocation check, are considered. The private key is tested by performing a signing operation. If more than one certificate qualifies, the most recently issued one is selected.
    - Warns if the selected certificate expires within the number of days specified by -ExpirationWarningDays (by default, 14 days or 10 percent of the certificate's lifetime, whichever is less), which indicates that autoenrollment is not renewing the certificate or that the renewed certificate does not qualify.
    - Reads the certificates currently bound to the NTDS service store. If the selected certificate is already bound, the import step is skipped.
    - Imports the selected certificate into the NTDS service store and reads the store back to confirm the certificate was added. If verification fails, or the import is declined when using -Confirm, no existing certificates are removed.
    - Removes any other certificates from the NTDS service store unless -KeepExisting is specified.
    - Signals AD DS to reload its server certificate using the renewServerCertificate rootDSE operation, then performs a TLS handshake to port 636 and warns if the certificate being served does not match the newly bound certificate. The check is repeated for a short time to allow AD DS to load the new certificate.

    If no qualifying certificate is found in the local machine personal store, the script terminates before making any changes. All changes to the NTDS service store support -WhatIf and -Confirm.

    A transcript of each run is written to %ProgramData%\RMHCI\PowerShell\Update-DcLdapsCertificate.log. Verbose output is enabled by default so the transcript records each certificate evaluated, the contents of the NTDS service store before any change, each decision made, and a completion summary. The log file is overwritten on each run, and the transcript is stopped whether the script completes normally or terminates with an error. If an error occurs, the error is recorded in the transcript and the script exits with code 1. The transcript is also written when using -WhatIf.

    To prevent the log from being tampered with, permissions on %ProgramData%\RMHCI and %ProgramData%\RMHCI\PowerShell are set on each run to allow access by SYSTEM and Administrators only. Other scripts that write to these folders must run elevated.

    Key outcomes are also written to the Application event log using the event source 'Update-DcLdapsCertificate', which is registered automatically on first run. If the event source cannot be registered, a warning is recorded in the transcript and the script continues. The following event IDs are used:

    1000 (Information) - New certificate imported into the NTDS service store and verified.
    1001 (Information) - Selected certificate is already bound to the NTDS service store. No import required.
    1002 (Information) - Previous certificate removed from the NTDS service store.
    1003 (Information) - LDAPS verified to be serving the new certificate.
    2000 (Warning) - Previous certificate not found in the NTDS service store during cleanup.
    2001 (Warning) - Unable to signal AD DS to reload its server certificate.
    2002 (Warning) - LDAPS is serving a certificate other than the newly bound certificate.
    2003 (Warning) - Unable to complete a TLS handshake to verify the LDAPS certificate.
    2004 (Warning) - Unable to remove a previous certificate from the NTDS service store.
    2005 (Warning) - The selected certificate expires soon. The event lists any other certificates issued from the template and the reason each was rejected.
    3000 (Error) - The script terminated with an error. No changes are made after this point. If no certificate qualified, the event lists each certificate issued from the template and the reason it was rejected.

    This script requires Administrator privileges and Windows PowerShell 5.1. No additional modules are required. Run it on each domain controller in the load balanced pool.

.PARAMETER TemplateName
    The name or display name of the certificate template used to issue the LDAPS certificate. The name is resolved to the template OID using Active Directory. The script terminates without making changes if the template is not found, if more than one template matches, or if the template is a version 1 template. Use either TemplateName or TemplateOid, not both.

.PARAMETER TemplateOid
    The object identifier (OID) of the certificate template used to issue the LDAPS certificate. The template OID can be found in the Certificate Templates console (certtmpl.msc) on the Extensions tab of the template under Certificate Template Information, or by running Get-CertificateTemplate from the ADCSTools module.

.PARAMETER LdapsServiceName
    The fully qualified DNS name clients use to connect to the load balanced LDAPS service, for example ldaps.lab.richardhicks.net. Only certificates that include this name in the subject alternative name are considered for binding. Including the domain controller's own fully qualified domain name is also recommended, but this script does not check for it. Specify internationalized names in Punycode format.

.PARAMETER KeepExisting
    Keeps other certificates in the NTDS service store. By default, all certificates other than the selected certificate are removed. When more than one certificate is present, AD DS may continue to serve a certificate other than the selected one, such as one that expires later. If so, event 2002 is logged and the script exits with code 2 on every run until the other certificates are removed.

.PARAMETER ExpirationWarningDays
    The number of days before the selected certificate expires to begin reporting a warning. The default is 14 days or 10 percent of the certificate's lifetime, whichever is less. For example, the warning begins 14 days before a one-year certificate expires and about 1.4 days before a 14-day certificate expires. A specified value is used as is, regardless of the certificate's lifetime. Specify 0 to disable the warning. Use a value shorter than the renewal period of the certificate template, otherwise the warning is reported before autoenrollment is due to renew the certificate.

.INPUTS
    None.

.OUTPUTS
    None. Progress is reported using Write-Verbose, which is enabled by default so the transcript is complete. Specify -Verbose:$false to suppress it. Warnings are issued if the selected certificate expires soon, if a certificate cannot be removed, or if LDAPS is not yet serving the new certificate. A transcript of each run is written to %ProgramData%\RMHCI\PowerShell\Update-DcLdapsCertificate.log, and key outcomes are written to the Application event log.

    The script sets the following exit codes:

    0 - Completed successfully, or no changes were made because -WhatIf was used or the import was declined.
    1 - Terminated with an error.
    2 - Completed with a problem. The selected certificate expires soon, a previous certificate could not be removed, or LDAPS could not be verified to be serving the new certificate. An expiration warning does not affect the exit code when using -WhatIf.

.EXAMPLE
    .\Update-DcLdapsCertificate.ps1 -TemplateName 'LDAPS' -LdapsServiceName 'ldaps.lab.richardhicks.net'

    Finds the newest valid certificate issued from the specified template that includes ldaps.lab.richardhicks.net in the subject alternative name, binds it to the NTDS service store, removes any other certificates from the NTDS store, and signals AD DS to reload its LDAPS certificate.

.EXAMPLE
    .\Update-DcLdapsCertificate.ps1 -TemplateName 'LDAPS' -LdapsServiceName 'ldaps.lab.richardhicks.net' -WhatIf

    Shows which certificate would be imported into the NTDS service store and which certificates would be removed, without making any changes to the store.

.EXAMPLE
    .\Update-DcLdapsCertificate.ps1 -TemplateOid '1.3.6.1.4.1.311.21.8.8722825.6961687.14830235.11733548.12561660.205.9081263.14230042' -LdapsServiceName 'ldaps.lab.richardhicks.net'

    Identifies the certificate template by its OID instead of its name, so no Active Directory lookup is required.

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

    [Parameter(Mandatory, ParameterSetName = 'TemplateName', HelpMessage = 'Enter the name or display name of the certificate template used to issue the LDAPS certificate.')]
    [ValidateNotNullOrEmpty()]
    [string]$TemplateName,

    [Parameter(Mandatory, ParameterSetName = 'TemplateOid', HelpMessage = 'Enter the OID of the certificate template used to issue the LDAPS certificate.')]
    [ValidatePattern('^\d+(\.\d+)+$')]
    [string]$TemplateOid,

    [Parameter(Mandatory, HelpMessage = 'Enter the fully qualified DNS name clients use to connect to the load balanced LDAPS service, for example ldaps.lab.richardhicks.net.')]
    [ValidatePattern('^(?=.{1,253}$)([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$')]
    [string]$LdapsServiceName,

    [switch]$KeepExisting,

    # When not specified, the default is reduced for certificates with a short lifetime
    [ValidateRange(0, 3650)]
    [int]$ExpirationWarningDays = 14

)

$ErrorActionPreference = 'Stop'

# Verbose output is enabled by default so the transcript records every step of the run, not only warnings and errors. An explicit -Verbose or -Verbose:$false is respected.
If (-not $PSBoundParameters.ContainsKey('Verbose')) {

    $VerbosePreference = 'Continue'

}

# Recorded in the transcript to identify which version of the script ran. Must match the version in the comment-based help.
$ScriptVersion = '2.2'

# Event source used for Application event log entries
$EventSource = 'Update-DcLdapsCertificate'

# Writes an entry to the Application event log and echoes it to the verbose, warning, or error stream so it also appears in the transcript. Each message is prefixed with its event ID so transcript entries can be correlated with event log entries. Event log failures are reported as warnings so they never interrupt the certificate update.
Function Write-ScriptEvent {

    [CmdletBinding()]

    Param (

        [Parameter(Mandatory)]
        [int]$EventId,

        [Parameter(Mandatory)]
        [ValidateSet('Information', 'Warning', 'Error')]
        [string]$EntryType,

        [Parameter(Mandatory)]
        [string]$Message

    )

    Switch ($EntryType) {

        'Warning' { Write-Warning "Event ${EventId}: $Message" }
        'Error' { Write-Error -Message "Event ${EventId}: $Message" -ErrorAction Continue }
        Default { Write-Verbose "Event ${EventId}: $Message" }

    }

    # Event log entries are not written during a -WhatIf run because no changes are made
    If ($WhatIfPreference) {

        Return

    }

    # An event log message cannot exceed 31,839 characters. The complete message is always recorded in the transcript.
    If ($Message.Length -gt 31000) {

        $Message = $Message.Substring(0, 31000) + '... (truncated)'

    }

    Try {

        Write-EventLog -LogName Application -Source $EventSource -EventId $EventId -EntryType $EntryType -Message $Message -ErrorAction Stop

    }

    Catch {

        Write-Warning "Unable to write event $EventId to the Application event log. $($_.Exception.Message)"

    }

}

# Compiles the helper used to open a service certificate store. The .NET X509Store class can only open user and computer stores by name, so the store is opened with the Windows CryptoAPI and the handle is passed to X509Store.
Function Initialize-ServiceCertificateStore {

    [CmdletBinding()]

    Param ()

    # A type can only be added once per session
    If ('Rmhci.ServiceCertificateStore' -as [type]) {

        Return

    }

    Add-Type -TypeDefinition @"
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Cryptography.X509Certificates;

namespace Rmhci
{
    public static class ServiceCertificateStore
    {
        // Opens only the registry store that belongs to the service. CERT_STORE_PROV_SYSTEM_W (10) could also include certificates from other stores.
        private const int CERT_STORE_PROV_SYSTEM_REGISTRY_W = 13;
        private const uint CERT_SYSTEM_STORE_SERVICES = 0x00050000;
        private const uint CERT_STORE_OPEN_EXISTING_FLAG = 0x00004000;
        private const uint CERT_STORE_READONLY_FLAG = 0x00008000;
        private const int ERROR_FILE_NOT_FOUND = 2;

        [DllImport("crypt32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr CertOpenStore(IntPtr storeProvider, uint encodingType, IntPtr cryptProvider, uint flags, string storeName);

        [DllImport("crypt32.dll", SetLastError = true)]
        private static extern bool CertCloseStore(IntPtr store, uint flags);

        // Returns null if the store is opened as read-only and does not exist
        public static X509Store Open(string serviceName, bool readOnly)
        {
            uint flags = CERT_SYSTEM_STORE_SERVICES;

            if (readOnly)
            {
                flags |= CERT_STORE_OPEN_EXISTING_FLAG | CERT_STORE_READONLY_FLAG;
            }

            IntPtr handle = CertOpenStore(new IntPtr(CERT_STORE_PROV_SYSTEM_REGISTRY_W), 0, IntPtr.Zero, flags, serviceName + "\\My");

            if (handle == IntPtr.Zero)
            {
                int error = Marshal.GetLastWin32Error();

                if (readOnly && error == ERROR_FILE_NOT_FOUND)
                {
                    return null;
                }

                throw new Win32Exception(error);
            }

            try
            {
                // X509Store duplicates the handle, so the original must be closed
                return new X509Store(handle);
            }
            finally
            {
                CertCloseStore(handle, 0);
            }
        }
    }
}
"@

}

# Returns a name that identifies a certificate in messages. Certificates issued from some templates, such as Kerberos Authentication, have no subject, so the first DNS name in the subject alternative name is used instead.
Function Get-CertificateDisplayName {

    [CmdletBinding()]
    [OutputType([string])]

    Param (

        [Parameter(Mandatory)]
        [System.Security.Cryptography.X509Certificates.X509Certificate2]$Certificate

    )

    If ($Certificate.Subject) {

        Return $Certificate.Subject

    }

    $DnsName = $Certificate.DnsNameList | Select-Object -First 1

    If ($DnsName.Unicode) {

        Return "DNS=$($DnsName.Unicode)"

    }

    Return 'no subject'

}

# Returns the thumbprint, display name, and expiration date of each certificate in a service's personal certificate store
Function Get-ServiceStoreCertificate {

    [CmdletBinding()]

    Param (

        [Parameter(Mandatory)]
        [string]$ServiceName

    )

    $Store = [Rmhci.ServiceCertificateStore]::Open($ServiceName, $true)

    # The store does not exist until a certificate has been added to it
    If ($null -eq $Store) {

        Return

    }

    Try {

        ForEach ($StoreCertificate in $Store.Certificates) {

            [PSCustomObject]@{

                Thumbprint  = $StoreCertificate.Thumbprint
                DisplayName = Get-CertificateDisplayName -Certificate $StoreCertificate
                NotAfter    = $StoreCertificate.NotAfter

            }

            $StoreCertificate.Dispose()

        }

    }

    Finally {

        $Store.Dispose()

    }

}

# Adds a certificate to a service's personal certificate store. The certificate's reference to its private key is copied with it. The key itself is not copied.
Function Add-ServiceStoreCertificate {

    [CmdletBinding()]

    Param (

        [Parameter(Mandatory)]
        [string]$ServiceName,

        [Parameter(Mandatory)]
        [System.Security.Cryptography.X509Certificates.X509Certificate2]$Certificate

    )

    $Store = [Rmhci.ServiceCertificateStore]::Open($ServiceName, $false)

    Try {

        $Store.Add($Certificate)

    }

    Finally {

        $Store.Dispose()

    }

}

# Removes a certificate from a service's personal certificate store. The private key is not deleted. Returns false if the certificate was not found.
Function Remove-ServiceStoreCertificate {

    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([bool])]

    Param (

        [Parameter(Mandatory)]
        [string]$ServiceName,

        [Parameter(Mandatory)]
        [string]$Thumbprint

    )

    $Removed = $false

    If ($PSCmdlet.ShouldProcess("$ServiceName service certificate store", "Remove certificate $Thumbprint")) {

        $Store = [Rmhci.ServiceCertificateStore]::Open($ServiceName, $false)

        Try {

            ForEach ($StoreCertificate in $Store.Certificates) {

                If ($StoreCertificate.Thumbprint -eq $Thumbprint) {

                    $Store.Remove($StoreCertificate)
                    $Removed = $true

                }

                $StoreCertificate.Dispose()

            }

        }

        Finally {

            $Store.Dispose()

        }

    }

    Return $Removed

}

# Resolves a certificate template name or display name to its OID using this domain controller's copy of Active Directory
Function Resolve-TemplateOid {

    [CmdletBinding()]
    [OutputType([string])]

    Param (

        [Parameter(Mandatory)]
        [string]$Name

    )

    $RootDse = $null
    $SearchRoot = $null
    $Searcher = $null
    $Results = $null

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
        $EscapedName = $Name.Replace('\', '\5c').Replace('*', '\2a').Replace('(', '\28').Replace(')', '\29').Replace("$([char]0)", '\00')

        $Searcher = New-Object -TypeName System.DirectoryServices.DirectorySearcher -ArgumentList $SearchRoot
        $Searcher.Filter = "(&(objectClass=pKICertificateTemplate)(|(cn=$EscapedName)(displayName=$EscapedName)))"
        $Searcher.PropertiesToLoad.AddRange([string[]]('cn', 'displayName', 'msPKI-Cert-Template-OID', 'msPKI-Template-Schema-Version'))
        $Results = $Searcher.FindAll()
        $Templates = @($Results)

        # A display name can be the same as the name of another template. The name is unique, so it takes precedence.
        If ($Templates.Count -gt 1) {

            $NameMatches = @($Templates | Where-Object { $_.Properties['cn'][0] -eq $Name })

            If ($NameMatches.Count -eq 1) {

                $Templates = $NameMatches

            }

        }

        If ($Templates.Count -eq 0) {

            Throw "Certificate template '$Name' was not found in Active Directory. No changes were made."

        }

        If ($Templates.Count -gt 1) {

            Throw "More than one certificate template has the display name '$Name': $(@($Templates | ForEach-Object { $_.Properties['cn'][0] }) -join ', '). Specify the template name instead. No changes were made."

        }

        # Certificates issued from version 1 templates do not contain the template OID, so they cannot be matched
        $SchemaVersion = $Templates[0].Properties['msPKI-Template-Schema-Version']

        If ($SchemaVersion.Count -eq 0 -or $SchemaVersion[0] -lt 2) {

            Throw "Certificate template '$Name' is a version 1 template, which is not supported. Use a duplicate of the template. No changes were made."

        }

        $Oid = $Templates[0].Properties['msPKI-Cert-Template-OID']

        If ($Oid.Count -eq 0) {

            Throw "Certificate template '$Name' does not have an OID. No changes were made."

        }

        Return [string]$Oid[0]

    }

    Finally {

        # PowerShell connects to the server when a method is called on a DirectoryEntry object. Using psbase avoids this, so cleanup cannot fail and hide the original error.
        If ($Results) { $Results.Dispose() }
        If ($Searcher) { $Searcher.Dispose() }
        If ($SearchRoot) { $SearchRoot.psbase.Dispose() }
        If ($RootDse) { $RootDse.psbase.Dispose() }

    }

}

# Tests whether the private key can be used by performing a signing operation. HasPrivateKey only reports that the certificate references a key, and it remains true if the key itself has been deleted. The test runs in the context of the account running the script, not the AD DS service.
Function Test-PrivateKey {

    [CmdletBinding()]
    [OutputType([bool])]

    Param (

        [Parameter(Mandatory)]
        [System.Security.Cryptography.X509Certificates.X509Certificate2]$Certificate

    )

    $Data = [byte[]](1, 2, 3, 4)
    $Hash = [System.Security.Cryptography.HashAlgorithmName]::SHA256
    $Key = $null

    Try {

        $Key = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($Certificate)

        If ($Key) {

            $Padding = [System.Security.Cryptography.RSASignaturePadding]::Pkcs1
            Return ($null -ne $Key.SignData($Data, $Hash, $Padding))

        }

        $Key = [System.Security.Cryptography.X509Certificates.ECDsaCertificateExtensions]::GetECDsaPrivateKey($Certificate)
        Return ($null -ne $Key -and $null -ne $Key.SignData($Data, $Hash))

    }

    Catch {

        Write-Verbose "Private key test failed for certificate $($Certificate.Thumbprint). $($_.Exception.Message)"
        Return $false

    }

    Finally {

        If ($Key) { $Key.Dispose() }

    }

}

# Signals AD DS to reload its server certificate
Function Request-LdapsCertificateReload {

    [CmdletBinding()]

    Param ()

    $RootDse = [adsi]'LDAP://localhost/RootDSE'
    [void]$RootDse.Put('renewServerCertificate', 1)
    [void]$RootDse.SetInfo()
    Write-Verbose 'AD DS server certificate reload requested.'

}

# Performs a TLS handshake to port 636 and returns the certificate the server presents
Function Get-LdapsCertificate {

    [CmdletBinding()]
    [OutputType([System.Security.Cryptography.X509Certificates.X509Certificate2])]

    Param (

        [Parameter(Mandatory)]
        [string]$ComputerName,

        [Parameter(Mandatory)]
        [string]$TargetHost

    )

    $TcpClient = $null
    $TlsStream = $null

    Try {

        $TcpClient = New-Object -TypeName System.Net.Sockets.TcpClient -ArgumentList $ComputerName, 636

        # Without these limits, a server that accepts the connection but never responds would hang the script
        $TcpClient.ReceiveTimeout = 10000
        $TcpClient.SendTimeout = 10000

        # Certificate validation is intentionally bypassed because the purpose is only to read which certificate the server presents
        $TlsStream = New-Object -TypeName System.Net.Security.SslStream -ArgumentList $TcpClient.GetStream(), $false, ({ $true } -as [System.Net.Security.RemoteCertificateValidationCallback])
        $TlsStream.AuthenticateAsClient($TargetHost)
        New-Object -TypeName System.Security.Cryptography.X509Certificates.X509Certificate2 -ArgumentList $TlsStream.RemoteCertificate

    }

    Finally {

        If ($TlsStream) { $TlsStream.Dispose() }
        If ($TcpClient) { $TcpClient.Dispose() }

    }

}

# Repeats the TLS handshake until the server presents one of the expected certificates or the attempts are exhausted, because AD DS may not load a new certificate immediately. Returns the certificate presented on the last attempt, or throws if the last attempt failed.
Function Wait-LdapsCertificate {

    [CmdletBinding()]
    [OutputType([System.Security.Cryptography.X509Certificates.X509Certificate2])]

    Param (

        [Parameter(Mandatory)]
        [string]$ComputerName,

        [Parameter(Mandatory)]
        [string]$TargetHost,

        [Parameter(Mandatory)]
        [string[]]$Thumbprint,

        [int]$MaximumAttempts = 6,

        [int]$DelaySeconds = 5

    )

    For ($Attempt = 1; $Attempt -le $MaximumAttempts; $Attempt++) {

        Try {

            Write-Verbose "Connecting to $ComputerName on port 636 to verify the certificate LDAPS is serving (attempt $Attempt of $MaximumAttempts)."
            $ServedCertificate = Get-LdapsCertificate -ComputerName $ComputerName -TargetHost $TargetHost

            If ($Thumbprint -contains $ServedCertificate.Thumbprint -or $Attempt -eq $MaximumAttempts) {

                Return $ServedCertificate

            }

        }

        Catch {

            If ($Attempt -eq $MaximumAttempts) { Throw }
            Write-Verbose "TLS handshake failed. $($_.Exception.Message)"

        }

        Start-Sleep -Seconds $DelaySeconds

    }

}

# Exit code returned by the script. 0 is success, 1 is a terminating error, and 2 is completed with a problem.
$ExitCode = 0

# Transcript location
$LogRoot = Join-Path -Path $env:ProgramData -ChildPath 'RMHCI'
$LogPath = Join-Path -Path $LogRoot -ChildPath 'PowerShell'
$LogFile = Join-Path -Path $LogPath -ChildPath 'Update-DcLdapsCertificate.log'
$TranscriptStarted = $false

# The Finally block guarantees the transcript is stopped whether the script completes normally or terminates with an error
Try {

    # Register the event log source on first run, before anything else, so any later failure can be recorded. Skipped during a -WhatIf run because no changes are made. A failure must not interrupt the certificate update, so it is reported once the transcript has started. New-EventLog does not support -WhatIf or -Confirm.
    $SourceRegistered = $false
    $SourceError = $null

    Try {

        If (-not $WhatIfPreference -and -not [System.Diagnostics.EventLog]::SourceExists($EventSource)) {

            New-EventLog -LogName Application -Source $EventSource -ErrorAction Stop
            $SourceRegistered = $true

        }

    }

    Catch {

        $SourceError = $_.Exception.Message

    }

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

    If ($SourceRegistered) {

        Write-Verbose "Registered event log source '$EventSource' in the Application log."

    }

    If ($SourceError) {

        Write-Warning "Unable to register event log source '$EventSource'. Events may not be written to the Application event log. $SourceError"

    }

    # The NTDS service store is only meaningful on a domain controller (ProductType 2)
    If ((Get-CimInstance -ClassName Win32_OperatingSystem).ProductType -ne 2) {

        Throw 'This script must be run on a domain controller. No changes were made.'

    }

    # Prepare access to the service certificate store before any changes are made
    Initialize-ServiceCertificateStore

    # Resolve the template name to its OID, which is what issued certificates contain
    If ($PSCmdlet.ParameterSetName -eq 'TemplateName') {

        $TemplateOid = Resolve-TemplateOid -Name $TemplateName
        $TemplateLabel = "'$TemplateName' ($TemplateOid)"
        Write-Verbose "Resolved certificate template '$TemplateName' to OID '$TemplateOid'."

    }

    Else {

        $TemplateLabel = "'$TemplateOid'"

    }

    # Name of the service whose certificate store is used for LDAPS. AD DS reads its LDAPS certificate from this store.
    $ServiceName = 'NTDS'

    # OID of the certificate template information extension (szOID_CERTIFICATE_TEMPLATE) found on certificates issued from version 2 and later templates
    $TemplateExtensionOid = '1.3.6.1.4.1.311.21.7'

    # OID of the Server Authentication enhanced key usage (szOID_PKIX_KP_SERVER_AUTH)
    $ServerAuthEkuOid = '1.3.6.1.5.5.7.3.1'

    # OID of the subject alternative name extension (szOID_SUBJECT_ALT_NAME2)
    $SanExtensionOid = '2.5.29.17'

    # The certificate template information extension is displayed as 'Template=<name>(<OID>), Major Version Number=<n>, Minor Version Number=<n>', or as 'Template=<OID>, ...' if Windows cannot resolve the template name. Requiring that the OID is not adjacent to another digit or period prevents a partial match against a longer OID.
    $TemplatePattern = '(?<![\d.]){0}(?![\d.])' -f [regex]::Escape($TemplateOid)

    # Determine the fully qualified domain name of this domain controller for logging and for the TLS handshake used to verify the bound certificate. The certificate itself is matched against the LDAPS service name rather than this name because clients connect through the load balancer using the service name.
    $ComputerSystem = Get-CimInstance -ClassName Win32_ComputerSystem
    $DcFqdn = '{0}.{1}' -f $ComputerSystem.DNSHostName, $ComputerSystem.Domain
    $Now = Get-Date

    Write-Verbose "Update-DcLdapsCertificate version $ScriptVersion starting on $DcFqdn for LDAPS service name '$LdapsServiceName'."
    Write-Verbose "Searching Cert:\LocalMachine\My for certificates issued from template $TemplateLabel valid for '$LdapsServiceName'."

    # Find all certificates issued from the specified template
    $TemplateCertificates = @(Get-ChildItem -Path Cert:\LocalMachine\My | Where-Object {

        $TemplateExtension = $_.Extensions[$TemplateExtensionOid]
        $TemplateExtension -and $TemplateExtension.Format($false) -match $TemplatePattern

    })

    Write-Verbose "Found $($TemplateCertificates.Count) certificate(s) issued from template $TemplateLabel."

    # Evaluate each certificate against the LDAPS requirements and record why any certificate is rejected so the log explains the outcome. The reasons are also collected so they can be included in the event log if no certificate qualifies or the selected certificate expires soon.
    $Rejections = @()
    $Candidates = @(ForEach ($Certificate in $TemplateCertificates) {

        $Reasons = @()
        $CertificateName = Get-CertificateDisplayName -Certificate $Certificate

        If (-not $Certificate.HasPrivateKey) { $Reasons += 'no private key' }
        ElseIf (-not (Test-PrivateKey -Certificate $Certificate)) { $Reasons += 'private key is missing or unusable' }
        If ($Certificate.NotBefore -gt $Now) { $Reasons += "not valid until $($Certificate.NotBefore)" }
        If ($Certificate.NotAfter -le $Now) { $Reasons += "expired $($Certificate.NotAfter)" }
        If ($Certificate.EnhancedKeyUsageList.ObjectId -notcontains $ServerAuthEkuOid) { $Reasons += 'missing Server Authentication EKU' }

        # DnsNameList falls back to the subject common name when there is no subject alternative name, so the extension must also be present
        If (-not $Certificate.Extensions[$SanExtensionOid] -or $Certificate.DnsNameList.Punycode -notcontains $LdapsServiceName) { $Reasons += "subject alternative name does not include '$LdapsServiceName'" }

        # Chain validation is only meaningful for a time valid certificate. It also fails for an expired certificate, which would duplicate the reason above. The chain status is recorded so an unreachable CRL can be distinguished from an untrusted or revoked certificate.
        If ($Certificate.NotBefore -le $Now -and $Certificate.NotAfter -gt $Now) {

            $Chain = New-Object -TypeName System.Security.Cryptography.X509Certificates.X509Chain

            Try {

                If (-not $Chain.Build($Certificate)) {

                    $Reasons += "chain validation failed ($($Chain.ChainStatus.Status -join ', '))"

                }

            }

            Finally {

                $Chain.Dispose()

            }

        }

        If ($Reasons.Count -eq 0) {

            Write-Verbose "Certificate $($Certificate.Thumbprint) ($CertificateName, expires $($Certificate.NotAfter)) meets all requirements."
            $Certificate

        }

        Else {

            $Rejection = "Certificate $($Certificate.Thumbprint) ($CertificateName, expires $($Certificate.NotAfter)) rejected: $($Reasons -join '; ')."
            Write-Verbose $Rejection
            $Rejections += $Rejection

        }

    })

    If ($Candidates.Count -eq 0) {

        If ($Rejections.Count -eq 0) {

            $Rejections += 'No certificates issued from this template were found.'

        }

        Throw "No valid certificate issued from template $TemplateLabel was found in Cert:\LocalMachine\My. The certificate must be time valid, have a usable private key, include the Server Authentication EKU, contain '$LdapsServiceName' in the subject alternative name, and pass chain and revocation validation. No changes were made.`r`n`r`n$($Rejections -join "`r`n")`r`n"

    }

    # If more than one certificate qualifies, use the most recently issued one. Expiration date is only a tiebreaker because a replacement certificate can have a shorter lifetime than the one it replaces.
    $NewCertificate = $Candidates | Sort-Object -Property NotBefore, NotAfter -Descending | Select-Object -First 1

    # Certificate details used throughout the rest of the script
    $NewThumbprint = $NewCertificate.Thumbprint
    $NewName = Get-CertificateDisplayName -Certificate $NewCertificate
    $NewNotAfter = $NewCertificate.NotAfter

    Write-Verbose "Selected certificate $NewThumbprint ($NewName) expiring $NewNotAfter."

    # The default is 14 days or 10 percent of the certificate's lifetime, whichever is less. Otherwise, a certificate with a lifetime of 14 days or less would always be reported as expiring soon. A value specified by the user is not changed.
    $WarningDays = $ExpirationWarningDays

    If (-not $PSBoundParameters.ContainsKey('ExpirationWarningDays')) {

        $WarningDays = [math]::Min([double]$ExpirationWarningDays, ($NewNotAfter - $NewCertificate.NotBefore).TotalDays * 0.1)

    }

    Write-Verbose "Expiration warning threshold is $([math]::Round($WarningDays, 1)) day(s)."

    # Autoenrollment should renew the certificate well before it expires. Warn if that has not happened, because the remaining checks succeed until the certificate expires. Any rejected certificates are included because a renewed certificate that does not qualify has the same effect.
    If ($WarningDays -gt 0 -and $NewNotAfter -le $Now.AddDays($WarningDays)) {

        $DaysRemaining = [math]::Floor(($NewNotAfter - $Now).TotalDays)
        $ExpirationMessage = "Certificate $NewThumbprint ($NewName) expires $NewNotAfter ($DaysRemaining full day(s) remaining), and no newer certificate issued from template $TemplateLabel qualifies. Verify that autoenrollment is renewing the certificate."

        If ($Rejections.Count -gt 0) {

            $ExpirationMessage += "`r`n`r`n$($Rejections -join "`r`n")`r`n"

        }

        Write-ScriptEvent -EventId 2005 -EntryType Warning -Message $ExpirationMessage

        If (-not $WhatIfPreference) {

            $ExitCode = 2

        }

    }

    # Read the certificates currently bound to the service store.
    $ExistingCertificates = @(Get-ServiceStoreCertificate -ServiceName $ServiceName)
    $ExistingThumbprints = @($ExistingCertificates | Select-Object -ExpandProperty Thumbprint)

    If ($ExistingCertificates.Count -eq 0) {

        Write-Verbose "The $ServiceName service store is empty."

    }

    Else {

        Write-Verbose "The $ServiceName service store currently contains $($ExistingCertificates.Count) certificate(s)."

        ForEach ($ExistingCertificate in $ExistingCertificates) {

            Write-Verbose "  $($ExistingCertificate.Thumbprint) ($($ExistingCertificate.DisplayName), expires $($ExistingCertificate.NotAfter))"

        }

    }

    # Track what changed so the completion summary can report it
    $Imported = $false
    $RemovedThumbprints = @()

    # Existing certificates are only removed when the new certificate is known to be bound
    $IsBound = $ExistingThumbprints -contains $NewThumbprint

    # Import the new certificate unless it is already bound
    If ($IsBound) {

        Write-ScriptEvent -EventId 1001 -EntryType Information -Message "Certificate $NewThumbprint ($NewName, expires $NewNotAfter) is already bound to the $ServiceName service store. No import required."

    }

    Else {

        Write-Verbose "Certificate $NewThumbprint is not bound to the $ServiceName service store and will be imported."

        If ($PSCmdlet.ShouldProcess("$ServiceName service certificate store", "Import certificate $NewThumbprint ($NewName)")) {

            Add-ServiceStoreCertificate -ServiceName $ServiceName -Certificate $NewCertificate

            # Read the store back to confirm the certificate was added before removing anything
            Write-Verbose "Reading the $ServiceName service store back to confirm certificate $NewThumbprint was added."
            $BoundThumbprints = @(Get-ServiceStoreCertificate -ServiceName $ServiceName | Select-Object -ExpandProperty Thumbprint)

            If ($BoundThumbprints -notcontains $NewThumbprint) {

                Throw "Certificate $NewThumbprint is not present in the $ServiceName service store after import. No existing certificates were removed."

            }

            Write-ScriptEvent -EventId 1000 -EntryType Information -Message "Certificate $NewThumbprint ($NewName, expires $NewNotAfter) was imported into the $ServiceName service store and verified."
            $Imported = $true
            $IsBound = $true

        }

    }

    # Remove any other certificates from the service store. Nothing is removed if the import was declined. A -WhatIf run continues so it can show what would be removed.
    $OldThumbprints = @()

    If (-not $IsBound -and -not $WhatIfPreference) {

        Write-Warning "Certificate $NewThumbprint was not imported. No existing certificates were removed."

    }

    ElseIf ($KeepExisting) {

        Write-Verbose "KeepExisting was specified. Other certificates in the $ServiceName service store will not be removed."

    }

    Else {

        $OldThumbprints = @($ExistingThumbprints | Where-Object { $_ -ne $NewThumbprint })
        Write-Verbose "Found $($OldThumbprints.Count) other certificate(s) to remove from the $ServiceName service store."

    }

    ForEach ($OldThumbprint in $OldThumbprints) {

        If ($PSCmdlet.ShouldProcess("$ServiceName service certificate store", "Remove certificate $OldThumbprint")) {

            # A failed removal must not prevent AD DS from being signaled to load the new certificate
            Try {

                $RemoveResult = Remove-ServiceStoreCertificate -ServiceName $ServiceName -Thumbprint $OldThumbprint -Confirm:$false

            }

            Catch {

                Write-ScriptEvent -EventId 2004 -EntryType Warning -Message "Unable to remove previous certificate $OldThumbprint from the $ServiceName service store. Error: $($_.Exception.Message)"
                $ExitCode = 2
                Continue

            }

            If ($RemoveResult) {

                Write-ScriptEvent -EventId 1002 -EntryType Information -Message "Previous certificate $OldThumbprint was removed from the $ServiceName service store."
                $RemovedThumbprints += $OldThumbprint

            }

            Else {

                Write-ScriptEvent -EventId 2000 -EntryType Warning -Message "Previous certificate $OldThumbprint was not found in the $ServiceName service store and could not be removed."

            }

        }

    }

    # Signal AD DS to reload its server certificate and confirm LDAPS is serving the new certificate
    If (($IsBound -or $WhatIfPreference) -and $PSCmdlet.ShouldProcess('Active Directory Domain Services', 'Reload server certificate (renewServerCertificate)')) {

        Try {

            Request-LdapsCertificateReload

        }

        Catch {

            Write-ScriptEvent -EventId 2001 -EntryType Warning -Message "Unable to signal AD DS to reload its server certificate. AD DS normally detects the new certificate automatically. Error: $($_.Exception.Message)"

        }

        Try {

            # The connection is made directly to this domain controller rather than to the load balanced service name so the certificate served by this server is the one verified. The LDAPS service name is passed as the target host to mirror what a client connecting through the load balancer would send.
            $ServedCertificate = Wait-LdapsCertificate -ComputerName $DcFqdn -TargetHost $LdapsServiceName -Thumbprint $NewThumbprint

            If ($ServedCertificate.Thumbprint -eq $NewThumbprint) {

                Write-ScriptEvent -EventId 1003 -EntryType Information -Message "LDAPS on $DcFqdn is serving certificate $NewThumbprint ($NewName, expires $NewNotAfter)."

            }

            Else {

                # Waiting does not help if AD DS prefers another certificate that was kept in the store
                If ($KeepExisting -and @($ExistingThumbprints | Where-Object { $_ -ne $NewThumbprint }).Count -gt 0) {

                    $ServedReason = "KeepExisting was specified and the $ServiceName service store contains other certificates, so AD DS may continue to serve one of them. If so, this event is logged on every run until the other certificates are removed."

                }

                Else {

                    $ServedReason = 'AD DS may need additional time to pick up the new certificate.'

                }

                Write-ScriptEvent -EventId 2002 -EntryType Warning -Message "LDAPS on $DcFqdn is serving certificate $($ServedCertificate.Thumbprint) ($(Get-CertificateDisplayName -Certificate $ServedCertificate), expires $($ServedCertificate.NotAfter)) rather than $NewThumbprint. $ServedReason"
                $ExitCode = 2

            }

        }

        Catch {

            Write-ScriptEvent -EventId 2003 -EntryType Warning -Message "Unable to complete a TLS handshake to $DcFqdn on port 636 to verify the LDAPS certificate. Error: $($_.Exception.Message)"
            $ExitCode = 2

        }

    }

    # Completion summary so the log states the outcome of the run without the reader having to infer it from the absence of an error
    If ($WhatIfPreference) {

        Write-Verbose 'Update-DcLdapsCertificate completed. No changes were made (WhatIf).'

    }

    ElseIf (-not $IsBound) {

        Write-Verbose 'Update-DcLdapsCertificate completed. No changes were made because the import was declined.'

    }

    ElseIf ($Imported) {

        Write-Verbose "Update-DcLdapsCertificate completed. Certificate $NewThumbprint was imported into the $ServiceName service store and $($RemovedThumbprints.Count) previous certificate(s) were removed."

    }

    Else {

        Write-Verbose "Update-DcLdapsCertificate completed. Certificate $NewThumbprint was already bound to the $ServiceName service store and $($RemovedThumbprints.Count) previous certificate(s) were removed."

    }

}

Catch {

    # Record the error in the transcript before exiting. A terminating error that propagates out of the script is rendered by the host only after the transcript has been stopped, so it would otherwise be missing from the log.
    $FailureMessage = "Update-DcLdapsCertificate failed at line $($_.InvocationInfo.ScriptLineNumber). $($_.Exception.Message)"

    # Errors raised by the script's own Throw statements are RuntimeExceptions and the message is self-explanatory. For any other exception, such as one from .NET, the exception type and script stack trace identify where it originated.
    If ($_.Exception.GetType() -ne [System.Management.Automation.RuntimeException]) {

        $FailureMessage += " Exception type: $($_.Exception.GetType().FullName)."

    }

    If ($_.ScriptStackTrace) {

        $FailureMessage += "`r`nStack trace:`r`n$($_.ScriptStackTrace)"

    }

    Write-ScriptEvent -EventId 3000 -EntryType Error -Message $FailureMessage
    $ExitCode = 1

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

Exit $ExitCode

# SIG # Begin signature block
# MIIk7AYJKoZIhvcNAQcCoIIk3TCCJNkCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCCFjJMOdR+9OZsA
# CPjlpRXi/OyBFg2Wo8vEI5XW9/4rK6CCH6YwggWNMIIEdaADAgECAhAOmxiO+dAt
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
# DjAMBgorBgEEAYI3AgEVMC8GCSqGSIb3DQEJBDEiBCCuZ2V2A+OoJYWsWzhcmhmE
# 4KAvFm47AzoTPdpvOgrk5DALBgcqhkjOPQIBBQAERzBFAiAUINzt8wHmH++lSGou
# m3wm02YMdfQNw/9pBTWnOpW3AAIhAIYR9N6hX7WRRxA4ZjOH2N5bP+lO0O1nuAZU
# MZrJajsloYIDJjCCAyIGCSqGSIb3DQEJBjGCAxMwggMPAgEBMH0waTELMAkGA1UE
# BhMCVVMxFzAVBgNVBAoTDkRpZ2lDZXJ0LCBJbmMuMUEwPwYDVQQDEzhEaWdpQ2Vy
# dCBUcnVzdGVkIEc0IFRpbWVTdGFtcGluZyBSU0E0MDk2IFNIQTI1NiAyMDI1IENB
# MQIQCE/cM09+RU7bww+P+ZIYNTANBglghkgBZQMEAgEFAKBpMBgGCSqGSIb3DQEJ
# AzELBgkqhkiG9w0BBwEwHAYJKoZIhvcNAQkFMQ8XDTI2MTIyNDAwMjQzMlowLwYJ
# KoZIhvcNAQkEMSIEIKCmSwrW0uYXRbSX9ul4kh2j5VyJyACZAawav9owwKBuMA0G
# CSqGSIb3DQEBAQUABIICABu3OUw7QAW4RGOPigpvZCvJZyLBPrJzuUtML0XD34jo
# 3H+RIIwhXVazTvpl8Gok+NkebQYC+r/4E8zKeBn7KTEEcAUWw3pwtOxH027EFCpZ
# yT2D7I6UjXXFMQm5b4AECDpWaDLBCK5H0nM9Xk7qZM6BAxIO7VJS4OES+RVwo/A2
# UVVAtXZDeX9BPN0yzwgrRsL0b2Ai7i1yTR8QtvOcj4E5r/g5DYyop0zfCit54Fx6
# DDT7VYpqPlJYRgRpAw6GXSvGceODUeqn/u/9TUwiAarovLe6a4uZ53LiiEZJxMMC
# d9iAPxZg1h7DJeHB1QU6Fv8Bu8JkJpMPdoyf48VD1o6La1+jP+H0vlUjfdfDvlMu
# +4gZ8F/QGXpel8/sWrtwVm2cCQc9bpKWuJcsvXyL2exIMoBORThlKyNVRb1FIMm0
# 3i9h01aRA5A2HGIzFP3iumwDWdTTRozWpv0EDl/n3/lFwHyssBCMRuhtIePuVtjr
# bE1HlUE8w+RlhpyMxszwbHkW/jJlB8h0dIXCKwUZh5/tE7DsMaOHdC/l8XczeTy4
# viGYWb01bsf2eIqS/x5HSLWEc5Zf90wbc3hCG3BnqrhmyKQP97D+xiAVGlPdhDge
# jsAppiNDPBBJnWZu0UQY3N8yEYi+PVX5SkR7UmFQyNygpiPeskTvpLlX+RuB1y4r
# SIG # End signature block
