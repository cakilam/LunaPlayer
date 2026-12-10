param(
    [string]$Token = $env:BAIDU_TOKEN,
    [string]$Site = "https://lunaplayer.xiangwhy.fun",
    [string[]]$Urls = @("https://lunaplayer.xiangwhy.fun/")
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($Token)) {
    throw "Missing Baidu push token. Pass -Token or set BAIDU_TOKEN."
}

$escapedSite = [uri]::EscapeDataString($Site)
$escapedToken = [uri]::EscapeDataString($Token)
$endpoint = "https://data.zz.baidu.com/urls?site=$escapedSite&token=$escapedToken"
$body = [string]::Join("`n", ($Urls | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }))

if ([string]::IsNullOrWhiteSpace($body)) {
    throw "No URL to submit."
}

$result = Invoke-RestMethod `
    -Uri $endpoint `
    -Method Post `
    -ContentType "text/plain" `
    -Body $body

$result | ConvertTo-Json -Depth 6
