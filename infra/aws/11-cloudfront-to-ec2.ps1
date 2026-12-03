# Step 11: point CloudFront at the EC2 instance instead of the load balancer.
#   before: Visitor --https--> CloudFront --http--> ALB --> ECS
#   after : Visitor --https--> CloudFront --http--> EC2 (nginx) --> containers
# The public URL (https://<id>.cloudfront.net) does not change; only the origin behind it.
# Rollback: run with -Origin <the load balancer's DNS name>.
# Usage:  .\infra\aws\11-cloudfront-to-ec2.ps1 [-Origin <dns name>]
param([string]$Origin)
. "$PSScriptRoot\config.ps1"
$tmp = Join-Path $env:TEMP "portfolio-cf"; New-Item -ItemType Directory -Force $tmp | Out-Null

if (-not $Origin) {
    # The EC2 instance's public DNS name (stable, because the Elastic IP is fixed).
    # CloudFront needs a DNS name as origin; a bare IP address isn't accepted.
    $Origin = aws ec2 describe-instances --region $Region `
        --filters "Name=tag:Name,Values=portfolio-ec2" "Name=instance-state-name,Values=running" `
        --query "Reservations[0].Instances[0].PublicDnsName" --output text
}
$id = aws cloudfront list-distributions --query "DistributionList.Items[?Comment=='portfolio-site'].Id | [0]" --output text

# Read-modify-write: CloudFront requires the full config back plus the ETag we read it with
# (optimistic locking: the update fails if someone else changed the config in between).
$raw  = aws cloudfront get-distribution-config --id $id | Out-String | ConvertFrom-Json
$etag = $raw.ETag
$cfg  = $raw.DistributionConfig
$current = $cfg.Origins.Items[0].DomainName
if ($current -eq $Origin) {
    Write-Host "  = origin already $Origin" -ForegroundColor DarkGray
} else {
    Write-Host "  origin: $current" -ForegroundColor DarkGray
    Write-Host "      ->  $Origin" -ForegroundColor Green
    $cfg.Origins.Items[0].DomainName = $Origin
    $file = Join-Path $tmp "distribution-update.json"
    ConvertTo-Json -InputObject $cfg -Depth 30 | Set-Content -Path $file -Encoding ascii
    aws cloudfront update-distribution --id $id --if-match $etag --distribution-config "file://$file" | Out-Null
    Write-Host "Waiting until all edge locations use the new origin (5-15 min)..." -ForegroundColor Cyan
    aws cloudfront wait distribution-deployed --id $id
}
$domain = aws cloudfront get-distribution --id $id --query "Distribution.DomainName" --output text
Write-Host "`nDone: https://$domain/ now served by $Origin" -ForegroundColor Green
