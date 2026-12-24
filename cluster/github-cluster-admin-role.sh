#!/usr/bin/env bash
# RailShack · SPDX-License-Identifier: Apache-2.0
# Run once in AWS CloudShell. Creates the role that the "Create cluster" and "Destroy cluster" workflows use.
#   GITHUB_REPO=<owner>/<repo> bash cluster/github-cluster-admin-role.sh
# It is separate from the CD role, which must not be able to create or delete clusters. No access keys are
# made: GitHub logs in with OIDC, and only from this repository's "cluster-admin" environment.
set -euo pipefail
: "${GITHUB_REPO:?set GITHUB_REPO=owner/repo}"
CLUSTER="${CLUSTER:-railshack}" REGION="${REGION:-ap-south-1}" ROLE="${ROLE:-railshack-github-cluster-admin}"
export AWS_PAGER=""
ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
id() { curl -fsS "https://api.github.com/$1" | python3 -c 'import json,sys;print(json.load(sys.stdin)["id"])'; }
OWNER="${GITHUB_REPO%%/*}" NAME="${GITHUB_REPO#*/}"
OWNER_ID="${OWNER_ID:-$(id "users/$OWNER")}"; REPO_ID="${REPO_ID:-$(id "repos/$GITHUB_REPO")}"
: "${OWNER_ID:?}" "${REPO_ID:?}"
DIR="$(mktemp -d)"
aws iam create-open-id-connect-provider --url https://token.actions.githubusercontent.com --client-id-list sts.amazonaws.com >/dev/null 2>&1 || true
cat > "$DIR/trust.json" <<JSON
{ "Version": "2012-10-17", "Statement": [{ "Effect": "Allow",
  "Principal": { "Federated": "arn:aws:iam::$ACCOUNT:oidc-provider/token.actions.githubusercontent.com" },
  "Action": "sts:AssumeRoleWithWebIdentity",
  "Condition": { "StringEquals": { "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
    "token.actions.githubusercontent.com:sub": [ "repo:$OWNER@$OWNER_ID/$NAME@$REPO_ID:environment:cluster-admin",
                                                 "repo:$GITHUB_REPO:environment:cluster-admin" ] } } }] }
JSON
cat > "$DIR/policy.json" <<JSON
{ "Version": "2012-10-17", "Statement": [
  { "Sid": "Cluster", "Effect": "Allow", "Action": "eks:*",
    "Resource": [ "arn:aws:eks:$REGION:$ACCOUNT:cluster/$CLUSTER", "arn:aws:eks:$REGION:$ACCOUNT:*/$CLUSTER/*" ] },
  { "Sid": "ClusterLists", "Effect": "Allow", "Action": [ "eks:List*", "eks:DescribeAddonVersions", "eks:DescribeAddonConfiguration", "eks:DescribeClusterVersions" ], "Resource": "*" },
  { "Sid": "Stack", "Effect": "Allow", "Action": "cloudformation:*", "Resource": "arn:aws:cloudformation:$REGION:$ACCOUNT:stack/eksctl-$CLUSTER-*/*" },
  { "Sid": "StackLists", "Effect": "Allow", "Action": [ "cloudformation:ListStacks", "cloudformation:DescribeStacks" ], "Resource": "*" },
  { "Sid": "Network", "Effect": "Allow", "Resource": "*", "Condition": { "StringEquals": { "aws:RequestedRegion": "$REGION" } },
    "Action": [ "ec2:Describe*", "ec2:CreateVpc", "ec2:DeleteVpc", "ec2:ModifyVpcAttribute", "ec2:CreateSubnet", "ec2:DeleteSubnet", "ec2:ModifySubnetAttribute",
      "ec2:CreateInternetGateway", "ec2:DeleteInternetGateway", "ec2:AttachInternetGateway", "ec2:DetachInternetGateway", "ec2:CreateNatGateway", "ec2:DeleteNatGateway",
      "ec2:AllocateAddress", "ec2:ReleaseAddress", "ec2:DisassociateAddress", "ec2:CreateRouteTable", "ec2:DeleteRouteTable", "ec2:CreateRoute", "ec2:DeleteRoute",
      "ec2:AssociateRouteTable", "ec2:DisassociateRouteTable", "ec2:CreateSecurityGroup", "ec2:DeleteSecurityGroup", "ec2:AuthorizeSecurityGroupIngress",
      "ec2:AuthorizeSecurityGroupEgress", "ec2:RevokeSecurityGroupIngress", "ec2:RevokeSecurityGroupEgress", "ec2:CreateTags", "ec2:DeleteTags" ] },
  { "Sid": "ClusterRoles", "Effect": "Allow", "Resource": "arn:aws:iam::$ACCOUNT:role/eksctl-$CLUSTER-*",
    "Action": [ "iam:CreateRole", "iam:DeleteRole", "iam:GetRole", "iam:TagRole", "iam:UntagRole", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies",
      "iam:GetRolePolicy", "iam:DeleteRolePolicy", "iam:ListInstanceProfilesForRole", "iam:UpdateAssumeRolePolicy" ] },
  { "Sid": "OnlyAwsEksPolicies", "Effect": "Allow", "Action": [ "iam:AttachRolePolicy", "iam:DetachRolePolicy" ], "Resource": "arn:aws:iam::$ACCOUNT:role/eksctl-$CLUSTER-*",
    "Condition": { "ArnLike": { "iam:PolicyARN": [ "arn:aws:iam::aws:policy/AmazonEKS*", "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistry*",
      "arn:aws:iam::aws:policy/AmazonElasticContainerRegistryPublicReadOnly" ] } } },
  { "Sid": "PassToEks", "Effect": "Allow", "Action": "iam:PassRole", "Resource": "arn:aws:iam::$ACCOUNT:role/eksctl-$CLUSTER-*",
    "Condition": { "StringEquals": { "iam:PassedToService": "eks.amazonaws.com" } } },
  { "Sid": "ReadOnlyChecks", "Effect": "Allow", "Action": [ "elasticloadbalancing:Describe*", "iam:GetOpenIDConnectProvider", "iam:ListOpenIDConnectProviders" ], "Resource": "*" },
  { "Sid": "ServiceRoles", "Effect": "Allow", "Action": [ "iam:CreateServiceLinkedRole", "iam:GetRole" ], "Resource": "arn:aws:iam::$ACCOUNT:role/aws-service-role/*" }
] }
JSON
if aws iam get-role --role-name "$ROLE" >/dev/null 2>&1; then aws iam update-assume-role-policy --role-name "$ROLE" --policy-document "file://$DIR/trust.json"
  aws iam update-role --role-name "$ROLE" --max-session-duration 7200 >/dev/null
else aws iam create-role --role-name "$ROLE" --assume-role-policy-document "file://$DIR/trust.json" --max-session-duration 7200 >/dev/null; fi
aws iam put-role-policy --role-name "$ROLE" --policy-name cluster-lifecycle --policy-document "file://$DIR/policy.json"
echo; echo "✅ Done. Add these two secrets in GitHub (Settings > Secrets and variables > Actions):"
echo "AWS_CLUSTER_ADMIN_ROLE_ARN = arn:aws:iam::$ACCOUNT:role/$ROLE"
echo "CLUSTER_ADMIN_ARN          = $(aws sts get-caller-identity --query Arn --output text)"
