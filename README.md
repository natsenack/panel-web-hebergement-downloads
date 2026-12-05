# Panel — téléchargements

Ce dépôt contient l’installateur et les paquets Linux compilés du panel. Les sources du produit sont conservées séparément dans un dépôt privé.

## Installer

Connecte-toi en SSH sur un Linux vierge, en root, puis lance :

```bash
curl -fL -o panel-installer.sh https://raw.githubusercontent.com/natsenack/panel-web-hebergement-downloads/main/install.sh
bash panel-installer.sh
```

Le script choisit le paquet amd64 ou ARM64, vérifie son empreinte, l’extrait et installe automatiquement les dépendances. Il configure PostgreSQL, les comptes système, les services et HTTPS, puis affiche l’adresse et la clé temporaire du wizard. Go, Node.js, npm, Git et jq ne sont pas des prérequis à préparer manuellement ; les outils de téléchargement nécessaires sont installés par le script.

À la première visite, crée ton compte administrateur dans le navigateur avec la clé affichée en SSH. Choisis ensuite le mode Personnel ou Hébergeur dans le wizard. Le mot de passe root du serveur n’est pas utilisé pour créer ce compte.

Indique un domaine ou un sous-domaine pour utiliser HTTPS avec Let’s Encrypt. Sans nom DNS, l’installateur utilise l’IPv4 du serveur sur `https://IP_DU_SERVEUR:8443` avec un certificat local : vérifie son empreinte affichée dans la console avant d’accepter l’avertissement du navigateur. Le port TCP 8443 doit être accessible. Derrière un NAT, l’option `--ipv4` permet de préciser l’adresse accessible.

## Version disponible

Version : **v0.1.0-experimental.20261205.10**. Cette version expérimentale est destinée aux essais sur un serveur vierge. L’installation a été testée sur Debian 13 et Ubuntu 24.04 sous WSL amd64. Le provisionneur, les quotas ext4/XFS et la rotation des clés sont également testés sous WSL ; le relais SMTP externe sera vérifié après configuration. Les autres familles Linux et l’exécution ARM64 restent à valider.

Le script préfère une version stable lorsqu’elle est disponible ; sinon il sélectionne la dernière version de test publiée. Une relance reprend la même version et conserve les données existantes. Il ne réalise aucune mise à niveau implicite.

Pour choisir une version précise :

```bash
bash panel-installer.sh --version v0.1.0-experimental.20261205.10
```

Les archives et leurs fichiers `.sha256` sont disponibles dans les [releases](https://github.com/natsenack/panel-web-hebergement-downloads/releases). Les archives automatiques « Source code » de GitHub ne sont pas les paquets du panel.
