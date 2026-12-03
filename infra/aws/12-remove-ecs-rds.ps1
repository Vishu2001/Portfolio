# Step 12: delete the old ECS + load balancer + RDS setup, now that CloudFront serves the site
# from EC2 (step 11). This is where the savings start.
#
# Deletes:  ECS services + cluster + task definitions, the load balancer, its listener and target
#           groups, the RDS instance (after a FINAL SNAPSHOT), the old security groups,
#           CloudWatch log groups, and the ECS task execution role.
# Keeps:    ECR repositories (EC2 pulls from them), CloudFront, the EC2 instance, the RDS snapshot.
#
# Refuses to run while CloudFront still points at the load balancer.
# Usage:  .\infra\aws\12-remove-ecs-rds.ps1
. "$PSScriptRoot\config.ps1"
function Test-Exists($value) { return ($value -and $value -ne "None") }

# ---------------------------------------------------------------- 0) safety check
$cfOrigin = aws cloudfront list-distributions `
    --query "DistributionList.Items[?Comment=='portfolio-site'].Origins.Items[0].DomainName | [0]" --output text
if ($cfOrigin -like "*elb.amazonaws.com") { throw "CloudFront still uses the load balancer ($cfOrigin). Run 11-cloudfront-to-ec2.ps1 first." }
Write-Host "CloudFront origin is $cfOrigin, safe to remove the old setup." -ForegroundColor DarkGray
$VpcId = aws ec2 describe-vpcs --region $Region --filters Name=is-default,Values=true --query "Vpcs[0].VpcId" --output text

# ---------------------------------------------------------------- 1) ECS services + cluster
Write-Host "`n[1/6] ECS" -ForegroundColor Cyan
foreach ($svc in @($ServiceApi, $ServiceWeb)) {
    $status = aws ecs describe-services --region $Region --cluster $Cluster --services $svc --query "services[0].status" --output text
    if ($status -eq "ACTIVE") {
        # --force: delete without first scaling to 0; ECS stops the tasks itself
        aws ecs delete-service --region $Region --cluster $Cluster --service $svc --force | Out-Null
        Write-Host "  - service $svc" -ForegroundColor Green
    } else { Write-Host "  = service $svc already gone" -ForegroundColor DarkGray }
}
Write-Host "  waiting for the services' tasks to stop..." -ForegroundColor DarkGray
aws ecs wait services-inactive --region $Region --cluster $Cluster --services $ServiceApi $ServiceWeb
foreach ($family in @($ServiceApi, $ServiceWeb)) {
    $arns = aws ecs list-task-definitions --region $Region --family-prefix $family --status ACTIVE --query "taskDefinitionArns" --output text
    foreach ($arn in ($arns -split "\s+" | Where-Object { $_ -and $_ -ne "None" })) {
        aws ecs deregister-task-definition --region $Region --task-definition $arn | Out-Null
    }
}
Write-Host "  - task definitions deregistered" -ForegroundColor Green
$clusterStatus = aws ecs describe-clusters --region $Region --clusters $Cluster --query "clusters[0].status" --output text
if ($clusterStatus -eq "ACTIVE") {
    aws ecs delete-cluster --region $Region --cluster $Cluster | Out-Null
    Write-Host "  - cluster $Cluster" -ForegroundColor Green
}

# ---------------------------------------------------------------- 2) load balancer
Write-Host "`n[2/6] Load balancer" -ForegroundColor Cyan
$AlbArn = aws elbv2 describe-load-balancers --region $Region --query "LoadBalancers[?LoadBalancerName=='$AlbName'].LoadBalancerArn" --output text
if (Test-Exists $AlbArn) {
    aws elbv2 delete-load-balancer --region $Region --load-balancer-arn $AlbArn   # also deletes its listeners
    Write-Host "  - $AlbName (waiting until it is gone...)" -ForegroundColor Green
    aws elbv2 wait load-balancers-deleted --region $Region --load-balancer-arns $AlbArn
} else { Write-Host "  = $AlbName already gone" -ForegroundColor DarkGray }
foreach ($tg in @($TgApi, $TgWeb)) {
    $tgArn = aws elbv2 describe-target-groups --region $Region --query "TargetGroups[?TargetGroupName=='$tg'].TargetGroupArn" --output text
    if (Test-Exists $tgArn) { aws elbv2 delete-target-group --region $Region --target-group-arn $tgArn; Write-Host "  - target group $tg" -ForegroundColor Green }
}

# ---------------------------------------------------------------- 3) RDS (final snapshot first)
Write-Host "`n[3/6] RDS" -ForegroundColor Cyan
$dbStatus = aws rds describe-db-instances --region $Region `
    --query "DBInstances[?DBInstanceIdentifier=='$DbInstanceId'].DBInstanceStatus | [0]" --output text
if (Test-Exists $dbStatus) {
    $snap = "$DbInstanceId-final-$(Get-Date -Format yyyyMMdd-HHmm)"
    # The snapshot keeps every row; restorable later with restore-db-instance-from-db-snapshot.
    # The RDS-managed password secret is deleted together with the instance.
    aws rds delete-db-instance --region $Region --db-instance-identifier $DbInstanceId `
        --final-db-snapshot-identifier $snap --delete-automated-backups | Out-Null
    Write-Host "  - $DbInstanceId (final snapshot: $snap). Waiting until deleted (5-10 min)..." -ForegroundColor Green
    aws rds wait db-instance-deleted --region $Region --db-instance-identifier $DbInstanceId
} else { Write-Host "  = $DbInstanceId already gone" -ForegroundColor DarkGray }

# ---------------------------------------------------------------- 4) security groups
Write-Host "`n[4/6] Security groups" -ForegroundColor Cyan
# The EC2 group was allowed into the RDS group for the data copy; that rule goes with the RDS group.
foreach ($name in @($SgRds, $SgEcs, $SgAlb)) {
    $id = aws ec2 describe-security-groups --region $Region --filters Name=group-name,Values=$name Name=vpc-id,Values=$VpcId `
        --query "SecurityGroups[0].GroupId" --output text
    if (Test-Exists $id) {
        # Rules that reference another group block deleting that group, so empty each group first
        $rules = aws ec2 describe-security-group-rules --region $Region --filters Name=group-id,Values=$id `
            --query "SecurityGroupRules[?IsEgress==``false``].SecurityGroupRuleId" --output text
        foreach ($r in ($rules -split "\s+" | Where-Object { $_ -and $_ -ne "None" })) {
            aws ec2 revoke-security-group-ingress --region $Region --group-id $id --security-group-rule-ids $r | Out-Null
        }
    }
}
foreach ($name in @($SgRds, $SgEcs, $SgAlb)) {
    $id = aws ec2 describe-security-groups --region $Region --filters Name=group-name,Values=$name Name=vpc-id,Values=$VpcId `
        --query "SecurityGroups[0].GroupId" --output text
    if (Test-Exists $id) {
        # Network interfaces of deleted tasks/ALB can take a minute to disappear: retry a few times
        for ($i = 1; $i -le 12; $i++) {
            try { aws ec2 delete-security-group --region $Region --group-id $id; Write-Host "  - $name" -ForegroundColor Green; break }
            catch { if ($i -eq 12) { throw }; Start-Sleep -Seconds 15 }
        }
    } else { Write-Host "  = $name already gone" -ForegroundColor DarkGray }
}

# ---------------------------------------------------------------- 5) log groups
Write-Host "`n[5/6] CloudWatch log groups" -ForegroundColor Cyan
foreach ($lg in @($LogGroupApi, $LogGroupWeb)) {
    $exists = aws logs describe-log-groups --region $Region --log-group-name-prefix $lg --query "logGroups[?logGroupName=='$lg'].logGroupName" --output text
    if ($exists) { aws logs delete-log-group --region $Region --log-group-name $lg; Write-Host "  - $lg" -ForegroundColor Green }
}

# ---------------------------------------------------------------- 6) ECS execution role
Write-Host "`n[6/6] IAM role $ExecRole" -ForegroundColor Cyan
$roleExists = aws iam list-roles --query "Roles[?RoleName=='$ExecRole'].RoleName" --output text
if ($roleExists) {
    $attached = aws iam list-attached-role-policies --role-name $ExecRole --query "AttachedPolicies[].PolicyArn" --output text
    foreach ($p in ($attached -split "\s+" | Where-Object { $_ -and $_ -ne "None" })) { aws iam detach-role-policy --role-name $ExecRole --policy-arn $p }
    $inline = aws iam list-role-policies --role-name $ExecRole --query "PolicyNames" --output text
    foreach ($p in ($inline -split "\s+" | Where-Object { $_ -and $_ -ne "None" })) { aws iam delete-role-policy --role-name $ExecRole --policy-name $p }
    aws iam delete-role --role-name $ExecRole
    Write-Host "  - $ExecRole" -ForegroundColor Green
}

Write-Host "`nOld setup removed. Running now: CloudFront -> EC2 ($cfOrigin). Kept: ECR repos, RDS final snapshot." -ForegroundColor Green
