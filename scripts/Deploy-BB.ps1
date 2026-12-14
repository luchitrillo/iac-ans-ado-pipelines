[CmdletBinding()]
param (
    [Parameter(Mandatory=$true)]
    [string]
    $user,
    [Parameter(Mandatory=$true)]
    [string]
    $secret,
    [Parameter(Mandatory=$true)]
    [string]
    $templateId,
    [Parameter(Mandatory=$true)]
    [string]
    $vars,
    [Parameter(Mandatory=$true)]
    [string]
    $credentials,
    [Parameter(Mandatory=$true)]
    [string]
    $bbName
)

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12;

function Get-Token {
    param(
        $user,
        $secret,
        $credentials,
        $towerApiUrl
    )

    # Generate Token
    $authorization = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("$user`:$secret"));

    $headers = New-Object "System.Collections.Generic.Dictionary[[String],[String]]";
    $headers.Add("Content-Type", "application/json");
    $headers.Add("Authorization", "Basic $($authorization)");

    $uri = "$($towerApiUrl)/me/";
    $response = Invoke-RestMethod -Uri $uri -Headers $headers -ErrorAction Stop;

    # Log into Tower
    $headers = New-Object "System.Collections.Generic.Dictionary[[String],[String]]";
    $headers.Add("Content-Type", "application/json");
    $headers.Add("Authorization", "Basic $($authorization)");

    $uri = "$($towerApiUrl)/users/$($response.Results.id)/personal_tokens/";
    $response = Invoke-RestMethod -Uri $uri -Method "POST" -Headers $headers -ContentType "application/json";

    return $response.token;
}

function Launch-Job {
    param(
        $token,
        $vars,
        $towerApiUrl,
        $templateId
    )

    # Run Job
    $headers = New-Object "System.Collections.Generic.Dictionary[[String],[String]]";
    $headers.Add("Content-Type", "application/json");
    $headers.Add("Authorization", "Bearer " + $token);

    $body = '{ "extra_vars":' + $vars + ', "credentials":' + $credentials + '}';

    $parsedBody = $body | ConvertFrom-Json

    Write-Host "##[section]##############################################################################################################################################################"
    Write-Host "--- Extra Vars ---"
    $parsedBody.extra_vars.PSObject.Properties | Sort-Object Name | Format-Table Name, Value -AutoSize

    Write-Host "--- Credentials ---"
    $parsedBody.credentials | ForEach-Object { Write-Host "- $_" }

    $uri = "$($towerApiUrl)/job_templates/$($templateId)/launch/";
    $response = Invoke-RestMethod -Uri $uri -Method "POST" -Body $body -Headers $headers;

    Write-Host "##[section]##############################################################################################################################################################"
    Write-Host "Ansible Tower Job Id: $($response.id)";
    Write-Host "Ansible Tower Job URL: $towerBaseUrl/#/jobs/playbook/$($response.id)";
    Write-Host "##[section]##############################################################################################################################################################"

    $jobId = $($response.id);

    Check-Status -token $token -towerApiUrl $towerApiUrl -jobId $jobId;
}

function Get-ResourceData {
    param(
        $token,
        $JobId,
        $BBName
    )

    $TemplateUrl = "$towerApiUrl/jobs/$JobId/stdout/?format=txt"

    $output = Invoke-RestMethod -Method Get -Uri "$TemplateUrl" -UseBasicParsing -ContentType "application/json" -Headers $Headers

    # Use regex on the entire output. The Tower stdout format can change,
    # so match any Azure resource ID starting with /subscriptions/ rather
    # than relying on a very specific "resource_id" prefix/escaping.
    # Exclude quotes, backslashes, whitespace and parentheses from the
    # captured ID so we don't include JSON escape characters like a
    # trailing "\\" or a wrapping ")" from Tower stdout formatting.
    $regex = [regex]'(?<id>\/subscriptions\/[^"\\ \r\n()]+)'
    $allMatches = $regex.Matches($output)

    # Map the building-block name to a substring that must appear in the
    # resource ID for it to be considered the *created* resource. Tower
    # stdout for a single BB can contain multiple Azure IDs (inputs as
    # well as outputs); without this filter the first ID wins, which is
    # often a dependency (e.g. the subnet passed in when deploying an
    # NSG) rather than the resource we just created.
    $bbTypeMap = @{
        'resource-group'                = '/resourceGroups/'
        'storage-account'               = '/providers/Microsoft.Storage/storageAccounts/'
        'data-lake-store-gen2'          = '/providers/Microsoft.Storage/storageAccounts/'
        'data-lake-store-gen-2'         = '/providers/Microsoft.Storage/storageAccounts/'
        'app-service-plan'              = '/providers/Microsoft.Web/serverfarms/'
        'web-app'                       = '/providers/Microsoft.Web/sites/'
        'azure-function-app'            = '/providers/Microsoft.Web/sites/'
        'app-insights'                  = '/providers/microsoft.insights/components/'
        'azure-logic-apps'              = '/providers/Microsoft.Logic/workflows/'
        'logic-app'                     = '/providers/Microsoft.Logic/workflows/'
        'key-vault'                     = '/providers/Microsoft.KeyVault/vaults/'
        'sql-server'                    = '/providers/Microsoft.Sql/servers/'
        'sql-database'                  = '/providers/Microsoft.Sql/servers/.+/databases/'
        'sql-managed-instance-server'   = '/providers/Microsoft.Sql/managedInstances/'
        'sql-managed-instance-database' = '/providers/Microsoft.Sql/managedInstances/.+/databases/'
        'virtual-network'               = '/providers/Microsoft.Network/virtualNetworks/'
        'subnet'                        = '/providers/Microsoft.Network/virtualNetworks/.+/subnets/'
        'network-security-group'        = '/providers/Microsoft.Network/networkSecurityGroups/'
        'application-gateway-waf-v2'    = '/providers/Microsoft.Network/applicationGateways/'
        'postgresql-flexible-server'    = '/providers/Microsoft.DBforPostgreSQL/flexibleServers/'
        'data-factory'                  = '/providers/Microsoft.DataFactory/factories/'
        'data-factory-v2'               = '/providers/Microsoft.DataFactory/factories/'
        'recovery-vault'                = '/providers/Microsoft.RecoveryServices/vaults/'
        'service-bus'                   = '/providers/Microsoft.ServiceBus/namespaces/'
        'azure-log-analytics'           = '/providers/Microsoft.OperationalInsights/workspaces/'
    }

    # vm-windows* family (e.g. vm-windows-V4.4.0, vm-windows-SQL)
    $bbLookupKey = if ($BBName -like 'vm-windows*') { 'vm-windows' } else { $BBName }
    if ($bbLookupKey -eq 'vm-windows') {
        $expectedFragment = '/providers/Microsoft.Compute/virtualMachines/'
    } else {
        $expectedFragment = $bbTypeMap[$bbLookupKey]
    }

    $meaningAllNames = New-Object PSObject
    $match = $null

    if ($allMatches.Count -gt 0) {
        if ($expectedFragment) {
            # Prefer the LAST match that fits the expected resource type
            # (the created resource is normally logged after its inputs).
            # For nested IDs like sql-database we use a regex fragment.
            $filtered = @($allMatches | Where-Object { $_.Groups['id'].Value -match $expectedFragment })

            # For non-nested types, exclude IDs that go deeper than the
            # expected segment (e.g. when deploying a virtual-network,
            # ignore IDs that end with /subnets/<name>).
            if ($expectedFragment -notmatch '\.\+') {
                $filtered = @($filtered | Where-Object {
                    $tail = ($_.Groups['id'].Value -split [regex]::Escape($expectedFragment), 2)[1]
                    $tail -and ($tail -notmatch '/')
                })
            }

            if ($filtered.Count -gt 0) {
                $match = $filtered[-1]
            } else {
                Write-Host "##[warning]No resource ID in Tower stdout matched expected type for bbName '$BBName' (fragment: $expectedFragment). Falling back to last /subscriptions/ match."
                $match = $allMatches[$allMatches.Count - 1]
            }
        } else {
            Write-Host "##[warning]No bbName-to-type mapping for '$BBName'. Falling back to last /subscriptions/ match."
            $match = $allMatches[$allMatches.Count - 1]
        }
    }

    if ($match) {
        $id = $match.Groups["id"].Value.TrimEnd('\')
        $name = ($id -split "/")[-1]

        Write-Host "Processing the Name of the Resource"
        $meaningAllNames | Add-Member -MemberType NoteProperty -Name "Name" -Value $name

        Write-Host "Processing the Resource ID"
        $meaningAllNames | Add-Member -MemberType NoteProperty -Name "ID" -Value $id
    } else {
        Write-Host "##[section]##############################################################################################################################################################"
        Write-Host "No match found for resource ID (bbName: $BBName)."
        Write-Host "Regex used: $($regex.ToString())"
        Write-Host "##[section]##############################################################################################################################################################"
    }

    return $meaningAllNames

}

# Check Job
function Check-Status {
    param(
        $token,
        $towerApiUrl,
        $jobId
    )

    do {
        $headers = New-Object "System.Collections.Generic.Dictionary[[String],[String]]";
        $headers.Add("Content-Type", "application/json");
        $headers.Add("Authorization", "Bearer " + $token);

        $uri = "$($towerApiUrl)/jobs/$jobId/";
        $response = Invoke-RestMethod -Uri $uri -Method "GET" -Headers $headers;

        $response.status;

        Start-Sleep -Seconds 15;
    } until($response.status -eq "successful" -OR $response.status -eq "failed");

    if ($response.status -eq "successful") {
        # Fetch resource details
        $resourceResponse = Get-ResourceData -JobID $($jobId) -BBName $bbName
        $resourceName = $resourceResponse.Name
        $resourceID = $resourceResponse.ID

        Write-Output ("##vso[task.setvariable variable=name;isOutput=true]$resourceName")
        Write-Output ("##vso[task.setvariable variable=id;isOutput=true]$resourceID")
        Write-Host "##[section]##############################################################################################################################################################"
        Write-Host "Resource Name: $resourceName"
        Write-Host "Resource ID: $resourceID"
        Write-Host "##[section]##############################################################################################################################################################"

        exit 0;
    } else {
        Write-Host "Deployment failed"
        exit 1;
    }
}

$towerBaseUrl = "https://tower.000ukso.sbp.eyclienthub.com";
# AAP gateway moved the controller API from /api/v2 to /api/controller/v2
$towerApiUrl = "$towerBaseUrl/api/controller/v2";

$token = Get-Token -user $user -secret $secret -towerApiUrl $towerApiUrl;

Launch-Job -token $token -vars $vars -credentials $credentials -towerApiUrl $towerApiUrl -templateId $templateId;
