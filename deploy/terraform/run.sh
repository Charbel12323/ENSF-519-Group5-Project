#!/usr/bin/env bash
# Runs Terraform for the Boardly Kubernetes server. Run it on the Ansible server:
#
#   ./run.sh apply <release>   create the server, or put it back the way the .tf files describe
#   ./run.sh plan              show what apply would change
#   ./run.sh destroy           delete the server; the next deploy creates a new one
#   ./run.sh output            print the server's addresses
#
# State lives in ~/.boardly/terraform. Back it up: without it, the next apply creates a second server.
# apply and output also write the Ansible inventory to ~/.boardly/inventory.ini.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work="$HOME/.boardly/terraform"
inventory="$HOME/.boardly/inventory.ini"
ssh_key="$HOME/.ssh/id_ed25519"

usage() {
  sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}
[ $# -ge 1 ] || usage

if [ ! -f "$ssh_key.pub" ]; then
  echo "Missing $ssh_key.pub. Create it with: ssh-keygen -t ed25519 -N '' -f $ssh_key" >&2
  exit 1
fi

mkdir -p "$work"
chmod 700 "$HOME/.boardly"
rm -f "$work"/*.tf
cp "$here"/*.tf "$work"/
if [ -f "$here/.terraform.lock.hcl" ]; then
  cp "$here/.terraform.lock.hcl" "$work"/
fi
cd "$work"

# This machine's region, private IP and image, from the EC2 metadata service.
token=$(curl -sf -m 3 -X PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 60")
metadata() { curl -sf -m 3 -H "X-aws-ec2-metadata-token: $token" "http://169.254.169.254/latest/meta-data/$1"; }

export TF_IN_AUTOMATION=1
export TF_CLI_ARGS="-no-color"
export TF_VAR_region="${AWS_REGION:-$(metadata placement/region)}"
export TF_VAR_ansible_cidr="$(metadata local-ipv4)/32"
# Same Ubuntu image as this machine. Only used when the server is first created.
export TF_VAR_ami_id="${BOARDLY_AMI_ID:-$(metadata ami-id)}"
export TF_VAR_public_key_path="$ssh_key.pub"

# Reuse the release already on the server so plan and destroy don't show a tag change.
current_release() {
  terraform output -raw release 2>/dev/null || echo manual
}

write_inventory() {
  local private_ip public_ip
  private_ip=$(terraform output -raw private_ip)
  public_ip=$(terraform output -raw public_ip)
  (
    umask 077
    cat > "$inventory" <<EOF
# Written by deploy/terraform/run.sh on every deploy.
[boardly_k8s]
boardly-k8s ansible_host=$private_ip

[boardly_k8s:vars]
ansible_user=ubuntu
# Set explicitly so Ansible doesn't warn about discovering it.
ansible_python_interpreter=/usr/bin/python3
ansible_ssh_private_key_file=$ssh_key
# The host key changes whenever the server is replaced, and it's only reachable inside the VPC.
ansible_ssh_common_args='-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null'
app_url=http://$public_ip:30000
EOF
  )
  echo
  echo "Server:  $private_ip (private), $public_ip (public)"
  echo "App URL: http://$public_ip:30000"
  echo "Ansible inventory: $inventory"
}

terraform init -input=false >/dev/null

case "$1" in
  apply)
    release="${2:?Usage: run.sh apply <release>}"
    terraform apply -input=false -auto-approve -var "release=$release"
    write_inventory
    ;;
  plan)
    terraform plan -input=false -var "release=$(current_release)"
    ;;
  destroy)
    # Asks for confirmation.
    terraform destroy -var "release=$(current_release)"
    rm -f "$inventory"
    ;;
  output)
    terraform output
    write_inventory
    ;;
  *)
    usage
    ;;
esac
