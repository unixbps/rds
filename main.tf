provider "aws" {
  region = "us-east-1"
}

# --- Lookup VPC and Subnets by Tags ---
data "aws_vpc" "ecs_vpc" {
  filter {
    name   = "tag:Name"
    values = ["main-vpc"]
  }
}

data "aws_subnet" "private_1" {
  filter {
    name   = "tag:Name"
    values = ["private-subnet-1"]
  }
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.ecs_vpc.id]
  }
}

data "aws_subnet" "private_2" {
  filter {
    name   = "tag:Name"
    values = ["private-subnet-2"]
  }
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.ecs_vpc.id]
  }
}

# --- Random password generator ---
resource "random_password" "rds_password" {
  length  = 32
  special = true
}

# --- Secrets Manager Secret ---
resource "aws_secretsmanager_secret" "rds_secret" {
  name        = "ecs-rds-postgres"
  description = "RDS Postgres credentials for ECS workloads"
}

# --- Secrets Manager Secret Version (store username + password) ---
resource "aws_secretsmanager_secret_version" "rds_secret_value" {
  secret_id     = aws_secretsmanager_secret.rds_secret.id
  secret_string = jsonencode({
    username = "admin"
    password = random_password.rds_password.result
  })
}

# --- DB Subnet Group ---
resource "aws_db_subnet_group" "rds_subnet_group" {
  name       = "rds-subnet-group"
  subnet_ids = [data.aws_subnet.private_1.id, data.aws_subnet.private_2.id]

  tags = {
    Name = "rds-subnet-group"
  }
}

# --- Security Group for RDS ---
resource "aws_security_group" "rds_sg" {
  name        = "rds-sg"
  description = "Allow DB access from ECS tasks"
  vpc_id      = data.aws_vpc.ecs_vpc.id

  ingress {
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/16"] # restrict to your VPC CIDR
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# --- RDS PostgreSQL Instance ---
resource "aws_db_instance" "postgres" {
  identifier              = "ecs-postgres"
  engine                  = "postgres"
  engine_version          = "14.17"
  instance_class          = "db.t4g.micro"
  allocated_storage       = 20
  storage_type            = "gp3"
  db_subnet_group_name    = aws_db_subnet_group.rds_subnet_group.name
  vpc_security_group_ids  = [aws_security_group.rds_sg.id]
  skip_final_snapshot     = true
  publicly_accessible     = false

  username = "postgres"
  password = random_password.rds_password.result

  tags = {
    Name = "ecs-postgres"
  }
}

# --- Store RDS Endpoint in SSM Parameter Store ---
resource "aws_ssm_parameter" "rds_endpoint" {
  name  = "/ecs/rds/postgres/endpoint"
  type  = "String"
  value = aws_db_instance.postgres.address
}

# --- Store Secret ARN in SSM Parameter Store ---
resource "aws_ssm_parameter" "rds_secret_arn" {
  name  = "/ecs/rds/postgres/secret_arn"
  type  = "String"
  value = aws_secretsmanager_secret.rds_secret.arn
}