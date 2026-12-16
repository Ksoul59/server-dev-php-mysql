# =============================================================================
# Vagrantfile — Provisionnement de la VM DevOps pour AfpaBike (PHP + MySQL)
# =============================================================================
# Inspiré de PROJET06 : 1 VM Debian 13 (trixie) sous libvirt/KVM avec Docker.
# Note : Ici, le dossier du projet (.) est synchronisé dans /vagrant pour que
# tu puisses builder le Dockerfile et lancer la stack directement dans la VM.

Vagrant.configure("2") do |config|
  # Image de base officielle Debian 13 (trixie) pour libvirt
  config.vm.box = "debian/trixie64"
  config.vm.box_version = "13.20260519.1"
  config.vm.box_check_update = false

  # Nom d'hôte de la machine virtuelle
  config.vm.hostname = "afpabike-lab"

  # Désactivation du dossier partagé (comme PROJET06 : évite les erreurs NFS/9p/permissions)
  config.vm.synced_folder ".", "/vagrant", disabled: true

  # Définition de la VM "afpabike"
  config.vm.define "afpabike" do |vm|
    # Configuration du fournisseur libvirt (KVM/QEMU)
    vm.vm.provider "libvirt" do |libvirt|
      libvirt.uri = "qemu:///system"
      libvirt.memory = 2048  # 2 Gio de RAM (suffisant pour Apache/PHP + MySQL 8)
      libvirt.cpus = 1       # 1 vCPU

      # Réseau de management isolé (identique à PROJET06)
      libvirt.management_network_name = "dmz-lab"
      libvirt.management_network_address = "192.168.100.0/24"
      libvirt.management_network_mode = "nat"
      libvirt.management_network_keep = true
    end

    # Copie du projet dans la VM (/home/vagrant/afpabike) sans avoir besoin de NFS/rsync/9p
    vm.vm.provision "file",
      source: ".",
      destination: "/home/vagrant/afpabike"

    # Provisionnement automatique de Docker Engine et Docker Compose au démarrage
    vm.vm.provision "shell",
      path: "scripts/provision-docker.sh",
      privileged: true
  end
end
