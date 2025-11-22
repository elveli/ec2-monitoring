# ec2-monitoring
ec2 monitoring using Grafana

```
terraform apply -var="public_key=$(cat ~/.ssh/id_rsa.pub)" -var="home_ip_cidr=x.x.x.x/32"
```