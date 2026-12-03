# sap-pull.ps1 - pulls latest POs and GRNs from SAP and saves them as CSV
# Works on Windows PowerShell 5.1

# ---- Settings (change only these) ----
$user = 'COMM_PRD_USER_NEW'
$pass = 'KWo3\-(9>bzCSd>cm+hDNHdN/%n7Yo[6>&$Z6A3l'     # keep the single quotes
$count = 20                        # how many latest POs / GRNs to fetch
# --------------------------------------

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$auth = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("${user}:${pass}"))
$headers = @{ Authorization = "Basic $auth" }
$base = 'https://my410944-api.s4hana.cloud.sap/sap/opu/odata/sap/'
$outDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }

function Get-SAP($path) {
    (Invoke-RestMethod -Uri ($base + $path) -Headers $headers).d.results
}

# SAP sends dates as /Date(1700000000000)/ - turn them into 2026-11-12
function D($v) {
    if ($v -match '(\d{10,})') {
        return [DateTimeOffset]::FromUnixTimeMilliseconds([int64]$matches[1]).UtcDateTime.ToString('yyyy-MM-dd')
    }
    return ''
}

# ---------- Purchase orders ----------
Write-Host "`nFetching latest $count purchase orders..." -ForegroundColor Cyan
try {
    $pos = Get-SAP ('API_PURCHASEORDER_PROCESS_SRV/A_PurchaseOrder?$orderby=CreationDate desc&$top=' + $count +
        '&$expand=to_PurchaseOrderItem/to_ScheduleLine&$format=json')
    $poRows = foreach ($po in $pos) {
        foreach ($it in $po.to_PurchaseOrderItem.results) {
            $sl = $it.to_ScheduleLine.results | Select-Object -First 1
            [pscustomobject]@{
                PO_Number      = $po.PurchaseOrder
                PO_Item        = $it.PurchaseOrderItem
                PO_Date        = D $po.PurchaseOrderDate
                Created_On     = D $po.CreationDate
                Vendor_Code    = $po.Supplier
                Material       = $it.Material
                Description    = $it.PurchaseOrderItemText
                Qty            = $it.OrderQuantity
                Unit           = $it.PurchaseOrderQuantityUnit
                Net_Price      = $it.NetPriceAmount
                Currency       = $it.DocumentCurrency
                Delivery_Date  = D $sl.ScheduleLineDeliveryDate
                WBS            = $it.YY1_WBSELEMENT_PDI
                WBS_2          = $it.YY1_WBSELEMENT1_PDI
                Fully_Received = $it.IsCompletelyDelivered
            }
        }
    }
    $poRows | Format-Table PO_Number, PO_Date, Vendor_Code, Material, Description, Qty, Net_Price, Delivery_Date, WBS -AutoSize
    $poRows | Export-Csv -Path (Join-Path $outDir 'sap_purchase_orders.csv') -NoTypeInformation -Encoding UTF8
    Write-Host "Saved: $(Join-Path $outDir 'sap_purchase_orders.csv')" -ForegroundColor Green
}
catch {
    Write-Host "PO fetch failed: $($_.Exception.Message)" -ForegroundColor Red
    if ($_.ErrorDetails) { Write-Host $_.ErrorDetails.Message }
}

# ---------- GRNs ----------
Write-Host "`nFetching latest $count goods movements (GRNs)..." -ForegroundColor Cyan
try {
    $docs = Get-SAP ('API_MATERIAL_DOCUMENT_SRV/A_MaterialDocumentHeader?$orderby=CreationDate desc&$top=' + $count +
        '&$expand=to_MaterialDocumentItem&$format=json')
    $grnRows = foreach ($h in $docs) {
        foreach ($it in $h.to_MaterialDocumentItem.results) {
            if ($it.GoodsMovementType -in @('101', '102')) {
                [pscustomobject]@{
                    GRN_Number   = $h.MaterialDocument
                    GRN_Year     = $h.MaterialDocumentYear
                    Posting_Date = D $h.PostingDate
                    Movement     = $it.GoodsMovementType     # 101 = received, 102 = reversed
                    PO_Number    = $it.PurchaseOrder
                    PO_Item      = $it.PurchaseOrderItem
                    Material     = $it.Material
                    Qty          = $it.QuantityInEntryUnit
                    Unit         = $it.EntryUnit
                    WBS          = $it.WBSElement
                    Vendor_Code  = $it.Supplier
                }
            }
        }
    }
    if ($grnRows) {
        $grnRows | Format-Table GRN_Number, Posting_Date, Movement, PO_Number, Material, Qty, WBS -AutoSize
        $grnRows | Export-Csv -Path (Join-Path $outDir 'sap_grns.csv') -NoTypeInformation -Encoding UTF8
        Write-Host "Saved: $(Join-Path $outDir 'sap_grns.csv')" -ForegroundColor Green
    }
    else {
        Write-Host "No GRNs (movement 101/102) in the latest $count documents. Try a bigger `$count." -ForegroundColor Yellow
    }
}
catch {
    Write-Host "GRN fetch failed: $($_.Exception.Message)" -ForegroundColor Red
    if ($_.ErrorDetails) { Write-Host $_.ErrorDetails.Message }
}

Write-Host "`nDone." -ForegroundColor Cyan