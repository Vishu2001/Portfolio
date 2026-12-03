# Step 9: one EC2 instance that will run the WHOLE stack with Docker Compose
# (nginx + frontend + backend + MySQL + Redis + Kafka), replacing ECS + ALB + RDS.
#
#   Visitor --https--> CloudFront --http:80--> EC2 (nginx) --> frontend:3000 / backend:8080
#
# What this script creates (safe to re-run; existing pieces are reused):
#   1) IAM role + instance profile: lets the instance pull images from ECR and be managed
#      through SSM Session Manager (a shell in the browser/CLI with NO SSH port and NO key pair)
#   2) Security group: port 80 ONLY from CloudFront's servers. Nothing else is open.
#   3) A rule letting the instance reach RDS on 3306 (only for the one-time data copy)
#   4) The instance: t4g.small (ARM/Graviton, 2 vCPU, 2 GB), Amazon Linux 2023, 30 GB disk.
#      On first boot, user data installs Docker + the Compose plugin and adds 2 GB of swap.
#   5) An Elastic IP: a fixed public address, so CloudFront's origin name never changes
#
# Usage:  .\infra\aws\09-ec2.ps1
. "$PSScriptRoot\config.ps1"
$tmp = Join-Path $env:TEMP "portfolio-ec2"; New-Item -ItemType Directory -Force $tmp | Out-Null
function Write-Json($name, $obj) {
    $path = Join-Path $tmp $name
    ConvertTo-Json -InputObject $obj -Depth 20 | Set-Content -Path $path -Encoding ascii
    return "file://$path"
}

$Ec2Name    = "portfolio-ec2"
$Ec2Role    = "portfolio-ec2-role"
$Ec2Profile = "portfolio-ec2-profile"
$SgEc2      = "portfolio-ec2-sg"
# t4g.small (2 vCPU, 2 GB, ARM): the largest Graviton type allowed on the AWS Free plan.
# 2 GB is tight for the whole stack, so the production compose file sets small memory limits
# and user data adds 2 GB of swap as a safety net.
$Ec2Type    = "t4g.small"

$VpcId   = aws ec2 describe-vpcs --region $Region --filters Name=is-default,Values=true --query "Vpcs[0].VpcId" --output text
$Subnets = (aws ec2 describe-subnets --region $Region --filters Name=vpc-id,Values=$VpcId --query "Subnets[].SubnetId" --output text) -split "\s+"
function Get-SgId($name) {
    aws ec2 describe-security-groups --region $Region --filters Name=group-name,Values=$name Name=vpc-id,Values=$VpcId `
        --query "SecurityGroups[0].GroupId" --output text
}

# ---------------------------------------------------------------- 1) IAM role for the instance
Write-Host "`n[1/5] IAM role + instance profile" -ForegroundColor Cyan
$roleExists = aws iam list-roles --query "Roles[?RoleName=='$Ec2Role'].RoleName" --output text
if (-not $roleExists) {
    # Trust policy: only the EC2 service may "wear" this role (on behalf of our instance)
    $trust = Write-Json "ec2-trust.json" @{
        Version   = "2012-10-17"
        Statement = @(@{ Effect = "Allow"; Principal = @{ Service = "ec2.amazonaws.com" }; Action = "sts:AssumeRole" })
    }
    aws iam create-role --role-name $Ec2Role --assume-role-policy-document $trust `
        --tags Key=project,Value=$Project | Out-Null
    Write-Host "  + created role $Ec2Role" -ForegroundColor Green
} else { Write-Host "  = role $Ec2Role exists" -ForegroundColor DarkGray }
# AWS-managed policies: SSM agent (remote shell + run commands) and read-only ECR (docker pull)
aws iam attach-role-policy --role-name $Ec2Role --policy-arn arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore
aws iam attach-role-policy --role-name $Ec2Role --policy-arn arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly

$profileExists = aws iam list-instance-profiles --query "InstanceProfiles[?InstanceProfileName=='$Ec2Profile'].InstanceProfileName" --output text
if (-not $profileExists) {
    # An instance profile is the "holder" that attaches a role to an EC2 instance
    aws iam create-instance-profile --instance-profile-name $Ec2Profile | Out-Null
    aws iam add-role-to-instance-profile --instance-profile-name $Ec2Profile --role-name $Ec2Role
    Write-Host "  + created instance profile $Ec2Profile (IAM needs ~10 s to propagate)" -ForegroundColor Green
    Start-Sleep -Seconds 10
} else { Write-Host "  = instance profile $Ec2Profile exists" -ForegroundColor DarkGray }

# ---------------------------------------------------------------- 2) security group
Write-Host "`n[2/5] Security group (port 80 from CloudFront only)" -ForegroundColor Cyan
$ec2SgId = Get-SgId $SgEc2
if (-not $ec2SgId -or $ec2SgId -eq "None") {
    $ec2SgId = aws ec2 create-security-group --region $Region --vpc-id $VpcId --group-name $SgEc2 `
        --description "Portfolio EC2: HTTP from CloudFront only" `
        --tag-specifications "ResourceType=security-group,Tags=[{Key=project,Value=$Project}]" `
        --query GroupId --output text
    Write-Host "  + created $SgEc2 ($ec2SgId)" -ForegroundColor Green
} else { Write-Host "  = $SgEc2 exists ($ec2SgId)" -ForegroundColor DarkGray }
# AWS-maintained list of CloudFront's origin-facing IP ranges
$cfPrefix = aws ec2 describe-managed-prefix-lists --region $Region `
    --filters Name=prefix-list-name,Values=com.amazonaws.global.cloudfront.origin-facing --query "PrefixLists[0].PrefixListId" --output text
$hasCf = aws ec2 describe-security-group-rules --region $Region --filters Name=group-id,Values=$ec2SgId `
    --query "SecurityGroupRules[?PrefixListId=='$cfPrefix'] | length(@)" --output text
if ($hasCf -eq "0") {
    aws ec2 authorize-security-group-ingress --region $Region --group-id $ec2SgId `
        --ip-permissions "IpProtocol=tcp,FromPort=80,ToPort=80,PrefixListIds=[{PrefixListId=$cfPrefix,Description=CloudFront only}]" | Out-Null
    Write-Host "  + port 80 allowed from CloudFront ($cfPrefix)" -ForegroundColor Green
} else { Write-Host "  = port 80 from CloudFront present" -ForegroundColor DarkGray }
# No port 22 rule on purpose: shell access goes through SSM Session Manager instead.

# ---------------------------------------------------------------- 3) temporary RDS access
Write-Host "`n[3/5] Let the instance reach RDS (for the one-time data copy)" -ForegroundColor Cyan
$rdsSgId = Get-SgId $SgRds
if ($rdsSgId -and $rdsSgId -ne "None") {
    $hasRds = aws ec2 describe-security-group-rules --region $Region --filters Name=group-id,Values=$rdsSgId `
        --query "SecurityGroupRules[?FromPort==``3306`` && ReferencedGroupInfo.GroupId=='$ec2SgId'] | length(@)" --output text
    if ($hasRds -eq "0") {
        aws ec2 authorize-security-group-ingress --region $Region --group-id $rdsSgId `
            --ip-permissions "IpProtocol=tcp,FromPort=3306,ToPort=3306,UserIdGroupPairs=[{GroupId=$ec2SgId,Description=EC2 data migration}]" | Out-Null
        Write-Host "  + $SgRds allows 3306 from $SgEc2" -ForegroundColor Green
    } else { Write-Host "  = rule present" -ForegroundColor DarkGray }
} else { Write-Host "  = no RDS security group found, skipping" -ForegroundColor DarkGray }

# ---------------------------------------------------------------- 4) the instance
Write-Host "`n[4/5] EC2 instance ($Ec2Type, ARM64)" -ForegroundColor Cyan
$InstanceId = aws ec2 describe-instances --region $Region `
    --filters "Name=tag:Name,Values=$Ec2Name" "Name=instance-state-name,Values=pending,running,stopping,stopped" `
    --query "Reservations[0].Instances[0].InstanceId" --output text
if (-not $InstanceId -or $InstanceId -eq "None") {
    # Latest Amazon Linux 2023 for ARM, from AWS's public SSM parameter (never a stale hard-coded AMI id)
    $Ami = aws ssm get-parameter --region $Region `
        --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64 --query Parameter.Value --output text

    # Runs once as root on first boot (cloud-init). Output: /var/log/cloud-init-output.log
    $userData = @'
#!/bin/bash
set -euxo pipefail
dnf install -y docker
systemctl enable --now docker
usermod -aG docker ec2-user
# Docker Compose v2 plugin (AL2023 doesn't package it): official static ARM64 binary
mkdir -p /usr/local/lib/docker/cli-plugins
curl -fsSL "https://github.com/docker/compose/releases/latest/download/docker-compose-linux-aarch64" \
  -o /usr/local/lib/docker/cli-plugins/docker-compose
chmod +x /usr/local/lib/docker/cli-plugins/docker-compose
# 2 GB swap: a safety net so a memory spike slows things down instead of killing a container
fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
echo '/swapfile swap swap defaults 0 0' >> /etc/fstab
# Where the compose file, nginx config and .env will live
mkdir -p /opt/portfolio && chown ec2-user:ec2-user /opt/portfolio
'@
    $userDataFile = Join-Path $tmp "user-data.sh"
    # cloud-init needs Unix line endings
    [IO.File]::WriteAllText($userDataFile, ($userData -replace "`r`n", "`n"))

    $blockDevices = Write-Json "block-devices.json" @(@{
        DeviceName = "/dev/xvda"
        Ebs = @{ VolumeSize = 30; VolumeType = "gp3"; Encrypted = $true; DeleteOnTermination = $true }
    })
    $InstanceId = aws ec2 run-instances --region $Region `
        --image-id $Ami --instance-type $Ec2Type `
        --subnet-id $Subnets[0] --security-group-ids $ec2SgId `
        --iam-instance-profile Name=$Ec2Profile `
        --block-device-mappings $blockDevices `
        --user-data "file://$userDataFile" `
        --metadata-options "HttpTokens=required,HttpEndpoint=enabled" `
        --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=$Ec2Name},{Key=project,Value=$Project}]" `
                             "ResourceType=volume,Tags=[{Key=Name,Value=$Ec2Name},{Key=project,Value=$Project}]" `
        --query "Instances[0].InstanceId" --output text
    Write-Host "  + launched $InstanceId (AMI $Ami)" -ForegroundColor Green
} else { Write-Host "  = instance exists: $InstanceId" -ForegroundColor DarkGray }
Write-Host "  waiting until it is running..." -ForegroundColor DarkGray
aws ec2 wait instance-running --region $Region --instance-ids $InstanceId

# ---------------------------------------------------------------- 5) Elastic IP
Write-Host "`n[5/5] Elastic IP (fixed public address)" -ForegroundColor Cyan
$eip = aws ec2 describe-addresses --region $Region --filters "Name=tag:Name,Values=$Ec2Name" `
    --query "Addresses[0].[AllocationId,AssociationId]" --output text
$allocId, $assocId = if ($eip -and $eip -ne "None") { $eip -split "\s+" } else { $null, $null }
if (-not $allocId -or $allocId -eq "None") {
    $allocId = aws ec2 allocate-address --region $Region --domain vpc `
        --tag-specifications "ResourceType=elastic-ip,Tags=[{Key=Name,Value=$Ec2Name},{Key=project,Value=$Project}]" `
        --query AllocationId --output text
    Write-Host "  + allocated $allocId" -ForegroundColor Green
}
if (-not $assocId -or $assocId -eq "None") {
    aws ec2 associate-address --region $Region --allocation-id $allocId --instance-id $InstanceId | Out-Null
    Write-Host "  + attached to $InstanceId" -ForegroundColor Green
} else { Write-Host "  = attached" -ForegroundColor DarkGray }

$info = aws ec2 describe-instances --region $Region --instance-ids $InstanceId `
    --query "Reservations[0].Instances[0].[PublicIpAddress,PublicDnsName]" --output text
$ip, $dns = $info -split "\s+"
Write-Host "`nInstance $InstanceId is up." -ForegroundColor Green
Write-Host "  Public IP : $ip"
Write-Host "  Public DNS: $dns   (CloudFront will use this as its origin)"
Write-Host "`nFirst boot installs Docker (~2 min). Open a shell on it (no SSH needed):"
Write-Host "  aws ssm start-session --region $Region --target $InstanceId" -ForegroundColor Yellow
