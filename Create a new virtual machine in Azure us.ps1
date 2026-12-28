Connect-AzAccount

$location = 'EastUS'
$vmName = 'myWindowsVM'
$resourceGroupName = 'myWindowsVM-rg'

# List the VM sizes available in East US before choosing a free-tier candidate.
$availableSizes = Get-AzVMSize -Location $location
$availableSizes | Select-Object Name, NumberOfCores, MemoryInMB | Format-Table -AutoSize

# B1s is commonly eligible for Azure free-account offers; confirm offer eligibility
# and regional availability in your subscription before proceeding.
$vmSize = 'Standard_B1s'
if (-not ($availableSizes.Name -contains $vmSize)) {
	throw "$vmSize is not available in $location. No VM was created."
}

$credential = Get-Credential -Message 'Enter the Windows VM administrator credentials'

New-AzVM `
	-ResourceGroupName $resourceGroupName `
	-Name $vmName `
	-Location $location `
	-Size $vmSize `
	-Image 'Win2022Datacenter' `
	-Credential $credential
