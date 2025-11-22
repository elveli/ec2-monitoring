# Configuration for the AWS Provider
terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

# Define the region
provider "aws" {
  region = var.aws_region
}

# --- VPC, Subnet, and Internet Access ---

# 1. Create a VPC
resource "aws_vpc" "app_vpc" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "Loki-Grafana-VPC"
  }
}

# 2. Create a Public Subnet
resource "aws_subnet" "public_subnet" {
  vpc_id                  = aws_vpc.app_vpc.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true # Instances get a public IP

  tags = {
    Name = "PublicSubnet-AZ1"
  }
}

# 3. Create an Internet Gateway (IGW)
resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.app_vpc.id

  tags = {
    Name = "Loki-Grafana-IGW"
  }
}

# 4. Create a Route Table
resource "aws_route_table" "public_rt" {
  vpc_id = aws_vpc.app_vpc.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = {
    Name = "PublicRouteTable"
  }
}

# 5. Associate the Route Table with the Subnet
resource "aws_route_table_association" "public_assoc" {
  subnet_id      = aws_subnet.public_subnet.id
  route_table_id = aws_route_table.public_rt.id
}

# 6. Data source for Availability Zones
data "aws_availability_zones" "available" {
  state = "available"
}

# --- Security and EC2 Instance ---

# 7. Create a Security Group (SG)
resource "aws_security_group" "app_sg" {
  vpc_id = aws_vpc.app_vpc.id
  name   = "loki-grafana-app-sg"
  description = "Allows SSH, Node.js (80), and Grafana (3000) access"

  # Ingress Rule: SSH from anywhere
  ingress {
    description = "Allow SSH inbound"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.home_ip_cidr]
  }

  # Ingress Rule: Node.js/HTTP UI (Port 80) from anywhere
  ingress {
    description = "Allow HTTP for Node.js App"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.home_ip_cidr]
  }

  # Ingress Rule: Grafana UI (Port 3000) from anywhere
  ingress {
    description = "Allow Grafana UI"
    from_port   = 3000
    to_port     = 3000
    protocol    = "tcp"
    cidr_blocks = [var.home_ip_cidr]
  }

  # Egress Rule: Allow all outbound traffic (instance can reach the internet)
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "Loki-Grafana-App-SG"
  }
}

# 8. Create a Key Pair for SSH access
resource "aws_key_pair" "app_key" {
  key_name   = "loki-grafana-key"
  public_key = var.public_key # IMPORTANT: Paste your local public key content here
}

# 9. Find the latest Ubuntu 22.04 LTS AMI (x86_64)
data "aws_ami" "ubuntu" {
  most_recent = true
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
  owners = ["099720109477"] # Canonical
}

# 10. EC2 Instance to host Node.js App, Loki, Promtail, and Grafana
resource "aws_instance" "monitoring_host" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  key_name                    = aws_key_pair.app_key.key_name
  subnet_id                   = aws_subnet.public_subnet.id
  vpc_security_group_ids      = [aws_security_group.app_sg.id]
  associate_public_ip_address = true
  user_data_replace_on_change = true
  # uuser_data                   = filebase64gzip("user_data.sh")
  user_data                   = base64encode("user_data.sh")

  tags = {
    Name = "NodeJS-Loki-Grafana-Host"
  }
}



# --- Outputs ---
output "public_ip" {
  description = "The public IP address of the EC2 instance"
  value       = aws_instance.monitoring_host.public_ip
}

output "grafana_url" {
  description = "The URL for the Grafana UI (Login with admin/admin)"
  value       = "http://${aws_instance.monitoring_host.public_ip}:3000"
}

output "nodejs_app_url" {
  description = "The URL for the Node.js application (Port 80)"
  value       = "http://${aws_instance.monitoring_host.public_ip}"
}
