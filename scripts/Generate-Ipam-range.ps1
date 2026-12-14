[CmdletBinding()]
param (
    [Parameter(Mandatory=$true)]
    [string]
    $Region,

    [Parameter(Mandatory=$true)]
    [string]
    $Name,

    [Parameter(Mandatory=$true)]
    [string]
    $var_ipamOrganization,

    [Parameter(Mandatory=$true)]
    [string]
    $NumberOfIps,

    [Parameter(Mandatory=$true)]
    [string]
    $variableName,

    [Parameter(Mandatory=$true)]
    [string]
    $spnID,

    [Parameter(Mandatory=$true)]
    [string]
    $spnSecret
)

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

Function Get-Token {
  param( $connection,[string]$uri)
  $formData = @{
    client_id = $connection.client_id
    client_secret = $connection.client_secret
    scope = 'openid profile offline_access'
    grant_type = 'client_credentials'
    resource = $connection.resource_id
  }

  Write-Host "getting token"
  $azureAdToken = Invoke-RestMethod -Uri $uri -Method Post -Body $formData -ContentType "application/x-www-form-urlencoded" #-SkipCertificateCheck
  return $azureAdToken.access_token
}

Function Invoke-Request {
  param( [string]$token,[string]$requestUri, $body)
  $res = Invoke-RestMethod -Header @{'Authorization' = 'Bearer ' + $token} -Uri $requestUri -Method 'POST' -ContentType 'application/json' -Verbose -Body ($body| ConvertTo-Json) #-SkipCertificateCheck
  return $res
}

Function ipam-range {
    param( [string]$Region,[string]$Name,[string]$var_ipamOrganization,[int]$NumberOfIps)
    $request = ''
    $names = @()
    $checkUri = "https://prod.p.api.ey.com/CTP-Core-Networking/ipam/api/Orgs/$var_ipamOrganization/IPRanges"
    $requestUri = "https://prod.p.api.ey.com/CTP-Core-Networking/ipam/api/IPRanges"
    $body = @{
        Region= $Region
        Name= $Name
        Organization= $var_ipamOrganization
        NumberOfIps= $NumberOfIps
    }

    $request = Invoke-Request -token $token -requestUri $requestUri -body $body

    return $request.name
}

$connection = @{
    client_id = $spnID
    client_secret = $spnSecret
    tenant_id = "5b973f99-77df-4beb-b27d-aa0c70b8482c"
    resource_id = "24503ecb-840d-4109-be5e-f96e182d709d"
}

$uri = 'https://login.microsoftonline.com/' + $connection.tenant_id + '/oauth2/token'
$token = Get-Token $connection $uri

Write-Output $resource

$output = ipam-range $Region $Name $var_ipamOrganization $NumberOfIps

Write-Host ("##vso[task.setvariable variable=$variableName]$output")

return $output