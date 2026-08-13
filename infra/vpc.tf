# Networking: a VPC with public subnets (ALB only) and private subnets (EKS
# worker nodes + pods), across var.az_count Availability Zones. Nothing here is
# hardcoded to a specific region - AZ names are discovered at plan time.
#
# Subnet tags below are load-bearing, not decoration:
#   kubernetes.io/cluster/<cluster-name> = shared   -> lets EKS/the ALB controller find these subnets at all
#   kubernetes.io/role/elb = 1                       -> tells the ALB controller "put internet-facing ALBs here"
#   kubernetes.io/role/internal-elb = 1              -> tells the ALB controller "put internal ALBs here"
# Without these, the AWS Load Balancer Controller can't auto-discover subnets
# and Ingress creation fails with a "couldn't auto-discover subnets" error.

data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, var.az_count)

  # Split the VPC CIDR into a public half and a private half first, so public
  # and private subnets can use *different* sizes (public: small, ALB-only;
  # private: larger, holds every pod IP) without any risk of overlap.
  public_block  = cidrsubnet(var.vpc_cidr, 1, 0)
  private_block = cidrsubnet(var.vpc_cidr, 1, 1)

  public_subnet_cidrs  = [for i in range(var.az_count) : cidrsubnet(local.public_block, var.public_subnet_newbits - 1, i)]
  private_subnet_cidrs = [for i in range(var.az_count) : cidrsubnet(local.private_block, var.private_subnet_newbits - 1, i)]
}

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-vpc"
  })
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-igw"
  })
}

# ---------------------------------------------------------------------------
# Public subnets - ALB lives here only. No worker nodes here.
# ---------------------------------------------------------------------------

resource "aws_subnet" "public" {
  count = var.az_count

  vpc_id                  = aws_vpc.this.id
  cidr_block              = local.public_subnet_cidrs[count.index]
  availability_zone       = local.azs[count.index]
  map_public_ip_on_launch = true

  tags = merge(local.common_tags, {
    Name                                         = "${local.name_prefix}-public-${local.azs[count.index]}"
    "kubernetes.io/cluster/${local.name_prefix}" = "shared"
    "kubernetes.io/role/elb"                     = "1"
  })
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-public-rt"
  })
}

resource "aws_route_table_association" "public" {
  count = var.az_count

  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# ---------------------------------------------------------------------------
# NAT - lets private-subnet nodes reach the internet (pull images, call AWS
# APIs) without themselves being reachable from the internet.
# ---------------------------------------------------------------------------

resource "aws_eip" "nat" {
  count = var.single_nat_gateway ? 1 : var.az_count

  domain = "vpc"

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-nat-eip-${count.index}"
  })
}

resource "aws_nat_gateway" "this" {
  count = var.single_nat_gateway ? 1 : var.az_count

  allocation_id = aws_eip.nat[count.index].id
  subnet_id     = aws_subnet.public[count.index].id

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-nat-${count.index}"
  })

  depends_on = [aws_internet_gateway.this]
}

# ---------------------------------------------------------------------------
# Private subnets - EKS worker nodes + pods live here.
# ---------------------------------------------------------------------------

resource "aws_subnet" "private" {
  count = var.az_count

  vpc_id            = aws_vpc.this.id
  cidr_block        = local.private_subnet_cidrs[count.index]
  availability_zone = local.azs[count.index]

  tags = merge(local.common_tags, {
    Name                                         = "${local.name_prefix}-private-${local.azs[count.index]}"
    "kubernetes.io/cluster/${local.name_prefix}" = "shared"
    "kubernetes.io/role/internal-elb"            = "1"
  })
}

# One route table per AZ when using per-AZ NAT gateways (so a NAT outage in
# one AZ can't take down routing in another); one shared route table when
# single_nat_gateway = true.
resource "aws_route_table" "private" {
  count = var.single_nat_gateway ? 1 : var.az_count

  vpc_id = aws_vpc.this.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = var.single_nat_gateway ? aws_nat_gateway.this[0].id : aws_nat_gateway.this[count.index].id
  }

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-private-rt-${count.index}"
  })
}

resource "aws_route_table_association" "private" {
  count = var.az_count

  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = var.single_nat_gateway ? aws_route_table.private[0].id : aws_route_table.private[count.index].id
}
