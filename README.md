# Atelier Preview

Aperçus dans le Finder pour les fichiers d'un atelier de gravure laser et d'impression 3D : **vignettes** à la place des icônes, et **barre espace** (Quick Look) pour voir le contenu avant d'ouvrir le bon logiciel.

Ce sont des extensions Quick Look natives. Il n'y a ni fenêtre, ni icône dans la barre des menus, ni service lancé au démarrage : macOS les lance quand le Finder en a besoin.

## Formats

| Format | Vignette | Barre espace |
|---|---|---|
| **DXF** (ASCII) | tracé redessiné | idem, en vectoriel. Hachures ignorées, textes approximatifs |
| **3MF** (Bambu Studio, Orca, standard) | image du plateau | **vue 3D** à faire tourner, couleurs des filaments, peinture approximative |
| **LightBurn** `.lbrn`, `.lbrn2` | image enregistrée par LightBurn | **tracés redessinés en vectoriel** ; image de LightBurn si le rendu serait incomplet ou trop différent |
| Bibliothèque LightBurn `.lbart` | mosaïque des 16 premières images | idem |
| **G-code** `.gcode` `.gc` `.nc` `.ngc` | vignette intégrée, sinon trajectoires | idem (impression 3D en isométrie, laser et fraisage vus de dessus) |
| **DWG** | image enregistrée dans le fichier, si présente | idem |
| **EPS**, **CDR** | image enregistrée dans le fichier, si présente | idem |

SVG, STL, AI et PDF restent gérés par macOS : Atelier Preview ne les déclare pas.

Le rendu G-code et DWG n'a été essayé que sur des fichiers de test. En cas de doute sur un rendu, le logiciel d'origine reste la référence.

## Installer sur un nouveau Mac

Il faut macOS 14 ou plus récent. Développé et utilisé sur Apple silicon ; non testé sur Mac Intel. Gratuit, sans compte développeur et sans Xcode complet.

1. Installer les outils de développement Apple (une seule fois) :

```bash
xcode-select --install
```

2. Récupérer le projet :

```bash
git clone https://github.com/pierrejungling/Atelier_Preview.git
```

3. Construire et installer :

```bash
cd Atelier_Preview && ./install.sh
```

4. Relancer le Finder (Option + clic droit sur son icône dans le Dock, « Relancer »). Sans cela, les anciennes icônes peuvent rester.

L'application est installée dans le dossier `Applications` du Mac (il faut un compte administrateur). Elle est compilée sur place et signée localement.

### Si rien ne s'affiche

- Vérifier que les extensions sont actives : **Réglages Système > Général > Ouverture et extensions**, rubrique Quick Look.
- Lister les extensions reconnues par macOS (trois lignes attendues) :

```bash
pluginkit -mAvvv | grep 'Atelier Preview.app'
```

- Vider le cache Quick Look, puis relancer le Finder :

```bash
qlmanage -r && qlmanage -r cache
```

Les applications par défaut au double-clic ne sont pas modifiées : l'application ne se propose pour ouvrir aucun fichier.

## Mettre à jour

```bash
git pull && ./install.sh
```

## Désinstaller

```bash
./uninstall.sh
```

## Structure

| Chemin | Rôle |
|---|---|
| `Sources/Core.swift` | dessin commun, lecture des archives ZIP |
| `Sources/DXF.swift` | lecture et tracé des DXF |
| `Sources/Mesh3MF.swift` | géométrie et couleurs des 3MF, scène 3D |
| `Sources/LightBurnVector.swift` | tracés, textes et images des projets LightBurn |
| `Sources/Orientation.swift` | compare le rendu LightBurn à l'image enregistrée (sens de vue, contrôle) |
| `Sources/GCode.swift` | trajectoires et vignettes G-code |
| `Sources/Embedded.swift` | images intégrées : 3MF, LightBurn, DWG, EPS, CDR |
| `Extensions/` | vignettes, aperçu 2D, aperçu 3D |
| `Host/` | petite application qui porte les extensions, et son icône (`AppIcon.icns`, composée dans `icon/icon.html`, régénérée par `python3 Host/icon/make.py` avec Chrome et la police Timeless) |
| `build.py` | construction avec `swiftc`, sans projet Xcode |

La construction se fait dans `~/Library/Caches`, car dans un dossier synchronisé (Documents sur iCloud) macOS ajoute des attributs que la signature refuse.

## Banc d'essai

Pour rendre des fichiers en PNG sans rien installer :

```bash
swiftc -O Sources/*.swift Tools/render.swift -o /tmp/atelier-render
```

Puis `/tmp/atelier-render <dossier de sortie> <fichiers...>`.
