Vagrant.configure("2") do |config|
  config.vm.box = "debian/bookworm64"
  config.vm.boot_timeout = 600

  # 1. NODO 1 DE DATOS (Arranca el clúster Galera)
  config.vm.define "serverdatosImanol" do |vm|
    vm.vm.hostname = "serverdatosImanol"
    vm.vm.network "private_network", ip: "192.168.56.31", virtualbox__intnet: "red_interna_imanol"
    vm.vm.provider "virtualbox" do |vb|
      vb.memory = "768"
      vb.cpus = 1
    end
    vm.vm.provision "shell", path: "provision/db_node.sh", args: ["1", "192.168.56.31"]
  end

  # 2. NODO 2 DE DATOS
  config.vm.define "serverdatos2Imanol" do |vm|
    vm.vm.hostname = "serverdatos2Imanol"
    vm.vm.network "private_network", ip: "192.168.56.32", virtualbox__intnet: "red_interna_imanol"
    vm.vm.provider "virtualbox" do |vb|
      vb.memory = "768"
      vb.cpus = 1
    end
    vm.vm.provision "shell", path: "provision/db_node.sh", args: ["2", "192.168.56.32"]
  end

  # 3. NODO 3 DE DATOS
  config.vm.define "serverdatos3Imanol" do |vm|
    vm.vm.hostname = "serverdatos3Imanol"
    vm.vm.network "private_network", ip: "192.168.56.33", virtualbox__intnet: "red_interna_imanol"
    vm.vm.provider "virtualbox" do |vb|
      vb.memory = "768"
      vb.cpus = 1
    end
    vm.vm.provision "shell", path: "provision/db_node.sh", args: ["3", "192.168.56.33"]
  end

  # 4. BALANCEADOR DE BASE DE DATOS (HAProxy)
  config.vm.define "proxyBBDDImanol" do |vm|
    vm.vm.hostname = "proxyBBDDImanol"
    vm.vm.network "private_network", ip: "192.168.56.20", virtualbox__intnet: "red_interna_imanol"
    vm.vm.provider "virtualbox" do |vb|
      vb.memory = "512"
      vb.cpus = 1
    end
    vm.vm.provision "shell", path: "provision/haproxy.sh"
  end

  # 5. SERVIDOR NFS + PHP-FPM + WORDPRESS
  config.vm.define "serverNFSImanol" do |vm|
    vm.vm.hostname = "serverNFSImanol"
    vm.vm.network "private_network", ip: "192.168.56.13", virtualbox__intnet: "red_interna_imanol"
    vm.vm.provider "virtualbox" do |vb|
      vb.memory = "512"
      vb.cpus = 1
    end
    vm.vm.provision "shell", path: "provision/nfs_php.sh"
  end

  # 6. SERVIDOR WEB 1 (Nginx + Cliente NFS)
  config.vm.define "serverweb1Imanol" do |vm|
    vm.vm.hostname = "serverweb1Imanol"
    vm.vm.network "private_network", ip: "192.168.56.11", virtualbox__intnet: "red_interna_imanol"
    vm.vm.provider "virtualbox" do |vb|
      vb.memory = "512"
      vb.cpus = 1
    end
    vm.vm.provision "shell", path: "provision/webserver.sh"
  end

  # 7. SERVIDOR WEB 2 (Nginx + Cliente NFS)
  config.vm.define "serverweb2Imanol" do |vm|
    vm.vm.hostname = "serverweb2Imanol"
    vm.vm.network "private_network", ip: "192.168.56.12", virtualbox__intnet: "red_interna_imanol"
    vm.vm.provider "virtualbox" do |vb|
      vb.memory = "512"
      vb.cpus = 1
    end
    vm.vm.provision "shell", path: "provision/webserver.sh"
  end

  # 8. BALANCEADOR FRONTAL (Expuesto a anfitrión en puerto 8080)
  config.vm.define "balanceadorImanol" do |vm|
    vm.vm.hostname = "balanceadorImanol"
    vm.vm.network "private_network", ip: "192.168.56.10", virtualbox__intnet: "red_interna_imanol"
    vm.vm.network "forwarded_port", guest: 80, host: 8080
    vm.vm.provider "virtualbox" do |vb|
      vb.memory = "512"
      vb.cpus = 1
    end
    vm.vm.provision "shell", path: "provision/balancer.sh"
  end
end