[CmdletBinding()]
param (
    [Parameter(Mandatory= $true)]
    [string]
    $feature_team,
    [Parameter(Mandatory= $true)]
    [string]
    $ResourceGroupName,
    [Parameter(Mandatory= $false)]
    [string]
    $ResourceName
    
)
#Install-Module -Name Az -Repository PSGallery -Force -AllowClobber
#Write-Host "**********************Connect Az Account****************"

$tags = @{"Feature_Team"=$feature_team}
Write-Host "Feature Team : $feature_team"
Write-Host "Resource Name : ${ResourceName}"

if($ResourceName -eq "N/A"){
    Write-Host "Executing if block"
    Write-Host "Resource Group Name: $ResourceGroupName"
    $resource = Get-AzResourceGroup -Name $ResourceGroupName
    $response = Update-AzTag -ResourceId $resource.ResourceId -Tag $tags -Operation Merge
    Write-Host $response
}
else{
    Write-Host "Executing else block"
    Write-Host "Resource Group Name: $ResourceGroupName"
    Write-Host "Resource Name : $ResourceName"
    $resource = Get-AzResource -Name $ResourceName -ResourceGroup $ResourceGroupName
    $response = Update-AzTag -ResourceId $resource.id -Tag $tags -Operation Merge
    Write-Host $response
}
