variable "project" {
  type    = string
  default = "emnify-msk-cross-region"
}

variable "primary_region" {
  type    = string
  default = "eu-central-1"
}

variable "secondary_region" {
  type    = string
  default = "eu-west-1"
}

variable "primary_vpc_cidr" {
  type    = string
  default = "10.10.0.0/16"
}

variable "secondary_vpc_cidr" {
  type    = string
  default = "10.20.0.0/16"
}

variable "primary_subnet_cidrs" {
  type    = list(string)
  default = ["10.10.1.0/24", "10.10.2.0/24", "10.10.3.0/24"]
}

variable "secondary_subnet_cidrs" {
  type    = list(string)
  default = ["10.20.1.0/24", "10.20.2.0/24", "10.20.3.0/24"]
}

variable "azs_primary" {
  type    = list(string)
  default = ["eu-central-1a", "eu-central-1b", "eu-central-1c"]
}

variable "azs_secondary" {
  type    = list(string)
  default = ["eu-west-1a", "eu-west-1b", "eu-west-1c"]
}

variable "kafka_version" {
  type    = string
  default = "3.9.x.kraft"
}

variable "broker_instance_type" {
  type    = string
  default = "kafka.m7g.large"
}

variable "broker_count" {
  type    = number
  default = 3
}

variable "broker_ebs_gib" {
  type    = number
  default = 100
}

variable "scram_username" {
  type    = string
  default = "emnify"
}

variable "scram_password" {
  type      = string
  sensitive = true
  default   = null
  # If null, generate via random_password (see kms_secrets.tf).
}

# At-rest encryption: null = AWS-managed key (as-built). Set to a CMK ARN to use a customer-managed key (see encryption docs).
variable "at_rest_kms_key_arn_primary" {
  type    = string
  default = null
}

variable "at_rest_kms_key_arn_secondary" {
  type    = string
  default = null
}

variable "alarm_email" {
  type    = string
  default = "<OPERATOR_EMAIL>"
}

variable "tags" {
  type    = map(string)
  default = { Project = "emnify-msk-cross-region" }
}
