# --- Variables for AWS Configuration ---

variable "aws_region" {
  description = "The AWS region to deploy the resources"
  type        = string
  default     = "us-west-2"
}

variable "public_key" {
  description = "The SSH public key content for EC2 access (e.g., from ~/.ssh/id_rsa.pub)"
  type        = string
  sensitive   = true # Mark as sensitive
}

variable "home_ip_cidr" {
  description = "Your home public IP address in CIDR format (e.g., 203.0.113.45/32) for SSH access."
  type        = string
  sensitive   = true # Mark as sensitive
}

variable "instance_type" {
  description = "ec2 instance type"
  type        = string
#  default     = "t2.micro"
  default     = "t2.medium"

}