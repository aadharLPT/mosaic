param([Parameter(Mandatory = $true)][string]$Path)

# Fills the table of contents and every other field through Word, so the document opens without the "update fields?" prompt.
$full = (Resolve-Path $Path).Path
$word = New-Object -ComObject Word.Application
$word.Visible = $false
try {
    $doc = $word.Documents.Open($full)
    $doc.Fields.Update() | Out-Null
    foreach ($toc in $doc.TablesOfContents) { $toc.Update() | Out-Null }
    $doc.Save()
    $doc.Close()
} finally {
    $word.Quit()
}
Write-Output "finalized $full"
