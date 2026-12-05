# ---------------- Test client (primary Region) ----------------
# Public subnet + IGW so the instance reaches SSM and package repos; egress-only SG; access via SSM Session Manager.
data "aws_ssm_parameter" "al2023_ami" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_internet_gateway" "testclient" {
  vpc_id = aws_vpc.primary.id
  tags   = merge(var.tags, { Name = "${var.project}-testclient-igw" })
}

resource "aws_subnet" "testclient_public" {
  vpc_id                  = aws_vpc.primary.id
  cidr_block              = "10.10.100.0/24"
  availability_zone       = var.azs_primary[0]
  map_public_ip_on_launch = true
  tags                    = merge(var.tags, { Name = "${var.project}-testclient-public" })
}

resource "aws_route_table" "testclient" {
  vpc_id = aws_vpc.primary.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.testclient.id
  }
  route {
    cidr_block                = var.secondary_vpc_cidr
    vpc_peering_connection_id = aws_vpc_peering_connection.this.id
  }
  tags = merge(var.tags, { Name = "${var.project}-testclient-rt" })
}

resource "aws_route_table_association" "testclient" {
  subnet_id      = aws_subnet.testclient_public.id
  route_table_id = aws_route_table.testclient.id
}

resource "aws_security_group" "testclient" {
  name        = "${var.project}-testclient-sg"
  description = "emnify msk test client (egress only)"
  vpc_id      = aws_vpc.primary.id
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = merge(var.tags, { Name = "${var.project}-testclient-sg" })
}

resource "aws_instance" "testclient" {
  ami                    = data.aws_ssm_parameter.al2023_ami.value
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.testclient_public.id
  vpc_security_group_ids = [aws_security_group.testclient.id]
  iam_instance_profile   = aws_iam_instance_profile.testclient.name

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  # Installs deps and drops the sample clients. templatefile keeps the .py in sync with scripts/testclient/.
  user_data = <<-EOT
    #!/bin/bash
    set -xe
    exec > /var/log/user-data.log 2>&1
    dnf install -y python3 python3-pip java-17-amazon-corretto
    pip3 install "kafka-python==2.0.2" aws-msk-iam-sasl-signer-python boto3
    mkdir -p /opt/testclient
    # Copy producer.py/consumer.py onto the host out of band (or bake into an AMI). See scripts/testclient/.
    echo READY > /opt/testclient/ready.txt
  EOT

  tags = merge(var.tags, { Name = "${var.project}-testclient" })
}
