# ---------------- VPCs ----------------
resource "aws_vpc" "primary" {
  cidr_block           = var.primary_vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = merge(var.tags, { Name = "${var.project}-primary-vpc", Role = "primary" })
}

resource "aws_vpc" "secondary" {
  provider             = aws.secondary
  cidr_block           = var.secondary_vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = merge(var.tags, { Name = "${var.project}-secondary-vpc", Role = "secondary" })
}

# ---------------- Broker subnets (3 AZ each) ----------------
resource "aws_subnet" "primary" {
  count             = 3
  vpc_id            = aws_vpc.primary.id
  cidr_block        = var.primary_subnet_cidrs[count.index]
  availability_zone = var.azs_primary[count.index]
  tags              = merge(var.tags, { Name = "${var.project}-primary-subnet-${var.azs_primary[count.index]}", Role = "primary" })
}

resource "aws_subnet" "secondary" {
  provider          = aws.secondary
  count             = 3
  vpc_id            = aws_vpc.secondary.id
  cidr_block        = var.secondary_subnet_cidrs[count.index]
  availability_zone = var.azs_secondary[count.index]
  tags              = merge(var.tags, { Name = "${var.project}-secondary-subnet-${var.azs_secondary[count.index]}", Role = "secondary" })
}

# ---------------- Broker security groups ----------------
resource "aws_security_group" "primary_broker" {
  name        = "${var.project}-primary-broker-sg"
  description = "MSK broker SG (primary)"
  vpc_id      = aws_vpc.primary.id
  tags        = merge(var.tags, { Name = "${var.project}-primary-broker-sg" })
}

resource "aws_security_group" "secondary_broker" {
  provider    = aws.secondary
  name        = "${var.project}-secondary-broker-sg"
  description = "MSK broker SG (secondary)"
  vpc_id      = aws_vpc.secondary.id
  tags        = merge(var.tags, { Name = "${var.project}-secondary-broker-sg" })
}

locals {
  broker_ports = [9094, 9096, 9098]
  cluster_cidrs = [var.primary_vpc_cidr, var.secondary_vpc_cidr]
}

resource "aws_security_group_rule" "primary_broker_ingress" {
  for_each          = { for p in local.broker_ports : tostring(p) => p }
  type              = "ingress"
  security_group_id = aws_security_group.primary_broker.id
  from_port         = each.value
  to_port           = each.value
  protocol          = "tcp"
  cidr_blocks       = local.cluster_cidrs
  description       = "MSK client access"
}

resource "aws_security_group_rule" "primary_broker_self" {
  type              = "ingress"
  security_group_id = aws_security_group.primary_broker.id
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  self              = true
  description       = "intra-cluster"
}

resource "aws_security_group_rule" "secondary_broker_ingress" {
  provider          = aws.secondary
  for_each          = { for p in local.broker_ports : tostring(p) => p }
  type              = "ingress"
  security_group_id = aws_security_group.secondary_broker.id
  from_port         = each.value
  to_port           = each.value
  protocol          = "tcp"
  cidr_blocks       = local.cluster_cidrs
  description       = "MSK client access"
}

resource "aws_security_group_rule" "secondary_broker_self" {
  provider          = aws.secondary
  type              = "ingress"
  security_group_id = aws_security_group.secondary_broker.id
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  self              = true
  description       = "intra-cluster"
}

# ---------------- Cross-Region VPC peering ----------------
resource "aws_vpc_peering_connection" "this" {
  vpc_id      = aws_vpc.primary.id
  peer_vpc_id = aws_vpc.secondary.id
  peer_region = var.secondary_region
  tags        = merge(var.tags, { Name = "${var.project}-peering" })
}

resource "aws_vpc_peering_connection_accepter" "secondary" {
  provider                  = aws.secondary
  vpc_peering_connection_id = aws_vpc_peering_connection.this.id
  auto_accept               = true
  tags                      = merge(var.tags, { Name = "${var.project}-peering" })
}

# Route peer CIDR via the peering in each VPC main route table
data "aws_route_table" "primary_main" {
  vpc_id = aws_vpc.primary.id
  filter {
    name   = "association.main"
    values = ["true"]
  }
}

data "aws_route_table" "secondary_main" {
  provider = aws.secondary
  vpc_id   = aws_vpc.secondary.id
  filter {
    name   = "association.main"
    values = ["true"]
  }
}

resource "aws_route" "primary_to_secondary" {
  route_table_id            = data.aws_route_table.primary_main.id
  destination_cidr_block    = var.secondary_vpc_cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.this.id
}

resource "aws_route" "secondary_to_primary" {
  provider                  = aws.secondary
  route_table_id            = data.aws_route_table.secondary_main.id
  destination_cidr_block    = var.primary_vpc_cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.this.id
}
