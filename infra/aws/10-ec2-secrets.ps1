# Step 10: production settings for the EC2 stack, stored in SSM Parameter Store (free tier).
#   /portfolio/prod/<NAME>  -> deploy.sh on the instance turns each one into NAME=value in .env
#
# Secrets are "SecureString" (encrypted with AWS's KMS key); plain settings are "String".
# The instance's IAM role may read ONLY this path. Values are never printed by this script.
#
#   DB_PASSWORD, MYSQL_ROOT_PASSWORD : generated randomly here (only if not set yet)
#   MAIL_* / NOTIFICATION_*          : copied from your local, git-ignored .env (Gmail App Password)
#   PUBLIC_ORIGIN                    : the CloudFront URL (allowed by CORS)
#   APP_KAFKA_ENABLED                : true = run Kafka + email notifications
#
# Usage:  .\infra\aws\10-ec2-secrets.ps1
. "$PSScriptRoot\config.ps1"
$Path    = "/portfolio/prod"
$Ec2Role = "portfolio-ec2-role"
$tmp = Join-Path $env:TEMP "portfolio-params"; New-Item -ItemType Directory -Force $tmp | Out-Null

function Test-Param($name) {
    $n = aws ssm describe-parameters --region $Region --parameter-filters "Key=Name,Values=$Path/$name" `
        --query "length(Parameters)" --output text
    return $n -ne "0"
}
# Value goes through a temp JSON file (deleted right after), not the command line,
# so it never shows up in process listings or shell history.
function Set-Param($name, $value, [switch]$Secure) {
    $file = Join-Path $tmp "$name.json"
    @{ Name = "$Path/$name"; Value = $value; Type = $(if ($Secure) { "SecureString" } else { "String" }); Overwrite = $true } |
        ConvertTo-Json | Set-Content -Path $file -Encoding ascii
    try { aws ssm put-parameter --region $Region --cli-input-json "file://$file" | Out-Null }
    finally { Remove-Item $file -Force }
    Write-Host "  + $Path/$name $(if ($Secure) { '(encrypted)' })" -ForegroundColor Green
}
function New-Password {
    # 32 random letters/digits (no symbols: they'd need escaping in JDBC URLs and shells)
    $chars = [char[]]'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'
    $bytes = New-Object byte[] 32
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
}

Write-Host "`n[1/3] Database passwords" -ForegroundColor Cyan
foreach ($name in @("DB_PASSWORD", "MYSQL_ROOT_PASSWORD")) {
    if (Test-Param $name) { Write-Host "  = $Path/$name exists (kept)" -ForegroundColor DarkGray }
    else { Set-Param $name (New-Password) -Secure }
}

Write-Host "`n[2/3] Mail + app settings" -ForegroundColor Cyan
$envFile = Join-Path $PSScriptRoot "..\..\.env"
$local = @{}
if (Test-Path $envFile) {
    foreach ($line in Get-Content $envFile) {
        if ($line -match '^\s*([A-Z_]+)\s*=\s*(.*?)\s*$') { $local[$Matches[1]] = $Matches[2] }
    }
}
foreach ($name in @("MAIL_USERNAME", "NOTIFICATION_TO", "NOTIFICATION_FROM")) {
    if ($local[$name]) { Set-Param $name $local[$name] } else { Write-Host "  ! $name missing in .env, skipped" -ForegroundColor Yellow }
}
if ($local["MAIL_PASSWORD"]) { Set-Param "MAIL_PASSWORD" $local["MAIL_PASSWORD"] -Secure }
else { Write-Host "  ! MAIL_PASSWORD missing in .env, skipped" -ForegroundColor Yellow }

$CfDomain = aws cloudfront list-distributions --query "DistributionList.Items[?Comment=='portfolio-site'].DomainName | [0]" --output text
Set-Param "PUBLIC_ORIGIN" "https://$CfDomain"
if (-not (Test-Param "APP_KAFKA_ENABLED")) { Set-Param "APP_KAFKA_ENABLED" "true" }
else { Write-Host "  = $Path/APP_KAFKA_ENABLED exists (kept)" -ForegroundColor DarkGray }

Write-Host "`n[3/3] Let the instance read $Path/* (and nothing else)" -ForegroundColor Cyan
$policyFile = Join-Path $tmp "read-params.json"
@{
    Version   = "2012-10-17"
    Statement = @(@{
        Effect   = "Allow"
        Action   = @("ssm:GetParametersByPath", "ssm:GetParameters", "ssm:GetParameter")
        Resource = @("arn:aws:ssm:${Region}:${AccountId}:parameter$Path", "arn:aws:ssm:${Region}:${AccountId}:parameter$Path/*")
    })
} | ConvertTo-Json -Depth 10 | Set-Content -Path $policyFile -Encoding ascii
aws iam put-role-policy --role-name $Ec2Role --policy-name read-portfolio-params --policy-document "file://$policyFile"
Write-Host "  + inline policy read-portfolio-params on $Ec2Role" -ForegroundColor Green
# (Decrypting SecureStrings uses the AWS-managed "aws/ssm" key, whose policy already allows
#  any role in this account that may read the parameter. No extra KMS permission needed.)

Write-Host "`nDone. Change a value later with:  aws ssm put-parameter --name $Path/<NAME> --value <v> --overwrite" -ForegroundColor Green
