@echo off
setlocal enabledelayedexpansion

echo =====================================
echo AWS ECS Fargate Deployment Script
echo =====================================
echo.

REM Project configuration
set PROJECT_NAME=jvdb-app
set TASK_FAMILY=!PROJECT_NAME!-task
set SERVICE_NAME=!PROJECT_NAME!-service

echo Project: !PROJECT_NAME!
echo Task Family: !TASK_FAMILY!
echo Service Name: !SERVICE_NAME!
echo.

REM AWS Configuration
echo === AWS Configuration ===
set /p AWS_REGION="Enter AWS Region (e.g., us-east-1): "
set /p CLUSTER_NAME="Enter ECS Cluster Name: "

if "!AWS_REGION!"==" " (
    echo ERROR: AWS Region is required
    exit /b 1
)
if "!CLUSTER_NAME!"==" " (
    echo ERROR: Cluster Name is required
    exit /b 1
)

echo.
echo Getting AWS Account ID...
for /f "delims=" %%i in ('aws sts get-caller-identity --query Account --output text') do set ACCOUNT_ID=%%i

if "!ACCOUNT_ID!"==" " (
    echo ERROR: Failed to retrieve AWS Account ID
    exit /b 1
)

echo AWS Account ID: !ACCOUNT_ID!
echo.

REM Network Configuration
echo === Network Configuration ===
set /p VPC_ID="Enter VPC ID: "
set /p SUBNETS_INPUT="Enter Subnet IDs (comma-separated, at least 2): "
set /p SECURITY_GROUP="Enter Security Group ID: "

if "!VPC_ID!"==" " (
    echo ERROR: VPC ID is required
    exit /b 1
)
if "!SUBNETS_INPUT!"==" " (
    echo ERROR: Subnet IDs are required
    exit /b 1
)
if "!SECURITY_GROUP!"==" " (
    echo ERROR: Security Group ID is required
    exit /b 1
)

REM Parse subnets
for /f "tokens=1,2 delims=," %%a in ("!SUBNETS_INPUT!") do (
    set SUBNET_1=%%a
    set SUBNET_2=%%b
)

REM Trim whitespace
set SUBNET_1=!SUBNET_1: =!
if "!SUBNET_2!"==" " set SUBNET_2=!SUBNET_1!
set SUBNET_2=!SUBNET_2: =!

echo VPC: !VPC_ID!
echo Subnets: !SUBNET_1!, !SUBNET_2!
echo Security Group: !SECURITY_GROUP!
echo.

REM Image Configuration
echo === Container Image Configuration ===
set /p IMAGE_URI="Enter ECR Image URI (e.g., 123456789.dkr.ecr.us-east-1.amazonaws.com/jvdb-app:latest): "

if "!IMAGE_URI!"==" " (
    echo ERROR: Image URI is required
    exit /b 1
)

echo Image URI: !IMAGE_URI!
echo.

REM Load Balancer Configuration
echo === Load Balancer Configuration ===
set /p NEEDS_LB="Do you need an Application Load Balancer for this service? (y/n): "

set TARGET_GROUP_ARN=
if /i "!NEEDS_LB!"=="y" (
    echo.
    echo Creating Application Load Balancer and Target Group...
    
    set TARGET_GROUP_NAME=!PROJECT_NAME!-tg
    for /f "delims=" %%i in ('aws elbv2 create-target-group --name !TARGET_GROUP_NAME! --protocol HTTP --port 8080 --vpc-id !VPC_ID! --target-type ip --health-check-enabled --health-check-protocol HTTP --health-check-path /actuator/health --health-check-interval-seconds 30 --health-check-timeout-seconds 5 --healthy-threshold-count 2 --unhealthy-threshold-count 3 --region !AWS_REGION! --query "TargetGroups[0].TargetGroupArn" --output text 2^>nul') do set TARGET_GROUP_ARN=%%i
    
    if "!TARGET_GROUP_ARN!"==" " (
        REM Target group might already exist
        for /f "delims=" %%i in ('aws elbv2 describe-target-groups --names !TARGET_GROUP_NAME! --region !AWS_REGION! --query "TargetGroups[0].TargetGroupArn" --output text 2^>nul') do set TARGET_GROUP_ARN=%%i
    )
    
    if "!TARGET_GROUP_ARN!"==" " (
        echo WARNING: Failed to create or find target group. Proceeding without load balancer.
        set NEEDS_LB=n
    ) else (
        echo Target Group ARN: !TARGET_GROUP_ARN!
        echo NOTE: You need to create an ALB and attach this target group manually or use an existing ALB.
    )
)

echo.

REM Check if cluster exists
echo === Checking ECS Cluster ===
aws ecs describe-clusters --clusters !CLUSTER_NAME! --region !AWS_REGION! >nul 2>&1
if !ERRORLEVEL! neq 0 (
    echo Cluster does not exist. Creating ECS cluster: !CLUSTER_NAME!
    aws ecs create-cluster --cluster-name !CLUSTER_NAME! --region !AWS_REGION!
    if !ERRORLEVEL! neq 0 (
        echo ERROR: Failed to create ECS cluster
        exit /b 1
    )
    echo ECS cluster created successfully
)
echo Cluster verified: !CLUSTER_NAME!
echo.

REM Prepare task definition
echo === Preparing Task Definition ===
copy ecs\task-definition.json ecs\task-definition-deployed.json >nul

powershell -Command "(Get-Content ecs\task-definition-deployed.json) -replace '{{IMAGE_URI}}','!IMAGE_URI!' | Set-Content ecs\task-definition-deployed.json"
powershell -Command "(Get-Content ecs\task-definition-deployed.json) -replace '{{AWS_REGION}}','!AWS_REGION!' | Set-Content ecs\task-definition-deployed.json"
powershell -Command "(Get-Content ecs\task-definition-deployed.json) -replace '{{ACCOUNT_ID}}','!ACCOUNT_ID!' | Set-Content ecs\task-definition-deployed.json"

echo Task definition prepared
echo.

REM Register task definition
echo === Registering Task Definition ===
for /f "delims=" %%i in ('aws ecs register-task-definition --cli-input-json file://ecs/task-definition-deployed.json --region !AWS_REGION! --query "taskDefinition.taskDefinitionArn" --output text') do set TASK_DEF_ARN=%%i

if "!TASK_DEF_ARN!"==" " (
    echo ERROR: Failed to register task definition
    exit /b 1
)

echo Task definition registered: !TASK_DEF_ARN!
echo.

REM Prepare service definition
echo === Preparing Service Definition ===
copy ecs\service-definition.json ecs\service-definition-deployed.json >nul

powershell -Command "(Get-Content ecs\service-definition-deployed.json) -replace '{{CLUSTER_NAME}}','!CLUSTER_NAME!' | Set-Content ecs\service-definition-deployed.json"
powershell -Command "(Get-Content ecs\service-definition-deployed.json) -replace '{{SUBNET_1}}','!SUBNET_1!' | Set-Content ecs\service-definition-deployed.json"
powershell -Command "(Get-Content ecs\service-definition-deployed.json) -replace '{{SUBNET_2}}','!SUBNET_2!' | Set-Content ecs\service-definition-deployed.json"
powershell -Command "(Get-Content ecs\service-definition-deployed.json) -replace '{{SECURITY_GROUP}}','!SECURITY_GROUP!' | Set-Content ecs\service-definition-deployed.json"

if /i "!NEEDS_LB!"=="y" (
    if not "!TARGET_GROUP_ARN!"==" " (
        powershell -Command "(Get-Content ecs\service-definition-deployed.json) -replace '{{TARGET_GROUP_ARN}}','!TARGET_GROUP_ARN!' | Set-Content ecs\service-definition-deployed.json"
    )
) else (
    REM Remove loadBalancers section
    powershell -Command "$content = Get-Content ecs\service-definition-deployed.json -Raw; $content = $content -replace '(?s),\s*\"loadBalancers\":\s*\[.*?\]', ''; $content = $content -replace ',\s*\"healthCheckGracePeriodSeconds\":\s*\d+', ''; Set-Content ecs\service-definition-deployed.json $content"
)

echo Service definition prepared
echo.

REM Check if service exists
echo === Checking ECS Service ===
for /f "delims=" %%i in ('aws ecs describe-services --cluster !CLUSTER_NAME! --services !SERVICE_NAME! --region !AWS_REGION! --query "services[0].serviceName" --output text 2^>nul') do set EXISTING_SERVICE=%%i

if "!EXISTING_SERVICE!"=="None" (
    set EXISTING_SERVICE=
)
if "!EXISTING_SERVICE!"==" " (
    echo Service does not exist. Creating new service: !SERVICE_NAME!
    aws ecs create-service --cli-input-json file://ecs/service-definition-deployed.json --region !AWS_REGION!
    
    if !ERRORLEVEL! neq 0 (
        echo ERROR: Failed to create ECS service
        exit /b 1
    )
    echo Service created successfully
) else (
    echo Service exists. Updating service: !SERVICE_NAME!
    aws ecs update-service --cluster !CLUSTER_NAME! --service !SERVICE_NAME! --task-definition !TASK_DEF_ARN! --force-new-deployment --region !AWS_REGION!
    
    if !ERRORLEVEL! neq 0 (
        echo ERROR: Failed to update ECS service
        exit /b 1
    )
    echo Service updated successfully
)

echo.

REM Wait for service stability
echo === Waiting for Service Stability ===
echo This may take several minutes...
aws ecs wait services-stable --cluster !CLUSTER_NAME! --services !SERVICE_NAME! --region !AWS_REGION!

if !ERRORLEVEL! neq 0 (
    echo WARNING: Service stability check timed out or failed
    echo Check the ECS console for service status
) else (
    echo Service is stable
)

echo.

REM Verify deployment
echo === Deployment Verification ===
aws ecs describe-services --cluster !CLUSTER_NAME! --services !SERVICE_NAME! --region !AWS_REGION! --query "services[0].{Status:status,Running:runningCount,Desired:desiredCount}" --output table

echo.
echo =====================================
echo Deployment Completed Successfully
echo =====================================
echo.
echo Cluster: !CLUSTER_NAME!
echo Service: !SERVICE_NAME!
echo Task Definition: !TASK_DEF_ARN!
if /i "!NEEDS_LB!"=="y" (
    if not "!TARGET_GROUP_ARN!"==" " (
        echo Target Group: !TARGET_GROUP_ARN!
        echo.
        echo NOTE: To access the application, attach an Application Load Balancer to the target group.
    )
)
echo.
echo CloudWatch Logs: /ecs/!PROJECT_NAME!
echo.
echo To view service status:
echo aws ecs describe-services --cluster !CLUSTER_NAME! --services !SERVICE_NAME! --region !AWS_REGION!
echo.
echo To view running tasks:
echo aws ecs list-tasks --cluster !CLUSTER_NAME! --service-name !SERVICE_NAME! --region !AWS_REGION!
echo.

REM Cleanup temporary files
del ecs\task-definition-deployed.json >nul 2>&1
del ecs\service-definition-deployed.json >nul 2>&1

endlocal