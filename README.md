# Atelier Preview

Aperçus dans le Finder pour les fichiers d'un atelier de gravure laser, d'impression 3D et de broderie : **vignettes** à la place des icônes, et **barre espace** (Quick Look) pour voir le contenu avant d'ouvrir le bon logiciel.

Ce sont des extensions Quick Look natives. Il n'y a ni fenêtre, ni icône dans la barre des menus, ni service lancé au démarrage : macOS les lance quand le Finder en a besoin.

## Formats

| Format | Vignette | Barre espace |
|---|---|---|
| **DXF** (ASCII) | tracé redessiné | idem, en vectoriel. Hachures ignorées, textes approximatifs |
| **3MF** (Bambu Studio, Orca, standard) | image du plateau | **vue 3D** à faire tourner, couleurs des filaments, peinture approximative |
| **GLB** (glTF binaire) | image du modèle 3D | **vue 3D** à faire tourner, couleurs et textures de base. Sans compression Draco/Meshopt, sans animations |
| **LightBurn** `.lbrn`, `.lbrn2` | image enregistrée par LightBurn | **tracés redessinés en vectoriel** ; image de LightBurn si le rendu serait incomplet ou trop différent |
| Bibliothèque LightBurn `.lbart` | mosaïque des 16 premières images | idem |
| **G-code** `.gcode` `.gc` `.nc` `.ngc` | vignette intégrée, sinon trajectoires | idem (impression 3D en isométrie, laser et fraisage vus de dessus) |
| **DWG** | image enregistrée dans le fichier, si présente | idem |
| **EPS**, **CDR** | image enregistrée dans le fichier, si présente | idem |
| **Broderie** `.pes` `.pec` (Brother), `.dst` (Tajima), `.exp` (Melco), `.jef` (Janome), `.vp3` (Pfaff, Husqvarna) | rendu des points en fil | idem, en vectoriel |

SVG, STL, AI et PDF restent gérés par macOS : Atelier Preview ne les déclare pas.

Le rendu G-code et DWG n'a été essayé que sur des fichiers de test. La broderie a été essayée sur un PES créé avec Ink/Stitch et sur ses conversions DST, EXP, JEF et VP3 ; le PEC seul n'a pas été essayé. En cas de doute sur un rendu, le logiciel d'origine reste la référence.

### Détail par format

| Format | Ce qui est lu, et les limites |
|---|---|
| DXF | Lignes, cercles, arcs, ellipses, polylignes (arcs compris), splines, `SOLID`/`TRACE`, `3DFACE`, lignes de repère, textes, blocs (`INSERT`, jusqu'à 8 niveaux) et cotes dessinées par leur bloc. Couleurs d'index 1 à 6, 8 et 9, les autres en noir. L'espace papier est écarté quand l'espace objet n'est pas vide. Le DXF **binaire** n'est pas lu |
| 3MF | Vignette : image du plateau (`plate_1.png` d'abord) ou vignette standard. Vue 3D : géométrie, composants, couleurs des filaments de Bambu Studio et Orca ; pièces non imprimables et volumes spéciaux (négatifs, modificateurs) masqués. Au-delà de 2 500 000 triangles, ou sans géométrie lisible, l'aperçu montre l'image du plateau |
| GLB | glTF 2.0 binaire, matériaux ramenés à leur couleur ou texture de base. La vignette est calculée par le processeur (sans Metal), chaque texture y étant réduite à sa couleur moyenne. Non gérés : Draco, Meshopt, buffers externes, accessors « sparse », animations, squelettes. Environ 8 000 000 de sommets au maximum |
| LightBurn | Tracés, rectangles, ellipses, polygones, groupes, textes, images bitmap et couleurs des calques (les calques de remplissage sont remplis). Les QR codes et codes-barres sont figurés par un rectangle. L'image enregistrée par LightBurn est montrée à la place si un tracé manque, en présence d'un réseau virtuel, si le rendu ressemble trop peu à cette image, ou si le fichier dépasse 80 Mo |
| G-code | Vignette du slicer (`; thumbnail begin`, la plus grande). Sinon les 25 premiers Mo sont tracés, 900 000 segments au maximum : `G0` à `G3`, unités mm ou pouces, positions absolues ou relatives |
| DWG | Aperçu BMP ou PNG enregistré par le logiciel de CAO. La géométrie n'est pas lue |
| EPS | Miniature XMP, aperçu TIFF (en-tête DOS) ou bitmap EPSI |
| CDR | CorelDRAW récent (archive ZIP) : `thumbnail` ou `page1` |
| PES, PEC | Points du bloc PEC, avec la palette Brother (64 couleurs). Les couleurs exactes propres aux PES récents ne sont pas lues |
| JEF | Points et couleurs de la palette Janome |
| VP3 | Points et couleurs RVB enregistrées |
| DST, EXP | Points seuls : ces formats n'enregistrent pas les couleurs, chaque changement de fil reçoit une couleur de substitution |

Broderie : les sauts et coupes ne sont pas dessinés, les liaisons réellement cousues le sont. Le tissu est écru, ou gris quand un fil clair s'y perdrait. Le fil est figuré à 0,36 mm ; le rendu ne simule ni le tissu ni la tension du fil.

Un fichier de 400 Mo ou plus n'a pas de vignette. Quand rien n'est lisible, le Finder garde son icône habituelle.

## Fonctionnement

L'application `Atelier Preview.app` (identifiant `be.lagravisterie.apercu`, version 1.0) ne fait que porter trois extensions, chacune dans son bac à sable :

| Extension | Rôle |
|---|---|
| `AtelierThumbnail.appex` | vignettes de tous les formats |
| `AtelierPreview.appex` | barre espace, dessins et images (tout sauf 3MF et GLB) |
| `AtelierPreview3D.appex` | barre espace en 3D (3MF et GLB) : glisser pour tourner, zoomer, déplacer |

Les types de fichiers propres à l'atelier (`be.lagravisterie.apercu.dxf`, `.3mf`, `.glb`, `.lbrn`, `.lbart`, `.gcode`, `.dwg`, `.pes`, `.dst`, `.exp`, `.jef`, `.vp3`) sont déclarés comme types *importés*. S'y ajoutent des types définis ailleurs : `com.bambulab.3mf`, `org.khronos.glb`, `com.adobe.encapsulated-postscript` (EPS) et `com.apple.disk-image-cdr` (extension `.cdr`), ainsi que `com.apple.symbol-export`, le type qu'Xcode attribue à `.exp` (un fichier texte de ce type est ignoré).

Aucune dépendance externe : Swift et les frameworks d'Apple (QuickLookUI, QuickLookThumbnailing, CoreGraphics, CoreText, ImageIO, Compression, SceneKit). Aucun réglage ni variable d'environnement pour l'usage, et aucune requête réseau.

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

Ce que fait `install.sh` : il construit avec `build.py`, retire les anciennes copies (y compris celle nommée « Apercu Atelier » dans `~/Applications`), copie la nouvelle dans `/Applications`, l'enregistre auprès de macOS (`lsregister`), l'ouvre une fois en arrière-plan et vide le cache Quick Look. `uninstall.sh` retire l'application de `/Applications` et de `~/Applications`, puis vide ce cache.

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
| `Sources/Load.swift` | choisit le lecteur selon l'extension du fichier |
| `Sources/Core.swift` | dessin commun, lecture des archives ZIP |
| `Sources/DXF.swift` | lecture et tracé des DXF |
| `Sources/Mesh3MF.swift` | géométrie et couleurs des 3MF, scène 3D |
| `Sources/MeshGLB.swift` | lecture des .glb, scène 3D et vignette rendue hors écran |
| `Sources/LightBurnVector.swift` | tracés, textes et images des projets LightBurn |
| `Sources/Orientation.swift` | compare le rendu LightBurn à l'image enregistrée (sens de vue, contrôle) |
| `Sources/GCode.swift` | trajectoires et vignettes G-code |
| `Sources/Embroidery.swift` | points et couleurs des fichiers de broderie, rendu en fil |
| `Sources/Embedded.swift` | images intégrées : 3MF, LightBurn, DWG, EPS, CDR |
| `Extensions/` | vignettes, aperçu 2D, aperçu 3D |
| `Host/` | petite application qui porte les extensions, et son icône (`AppIcon.icns`, composée dans `icon/icon.html`, régénérée par `python3 Host/icon/make.py` avec Chrome et la police Timeless) |
| `build.py` | construction avec `swiftc`, sans projet Xcode |
| `install.sh`, `uninstall.sh` | installation et désinstallation |
| `Tools/render.swift` | banc d'essai en ligne de commande |

La construction se fait dans `~/Library/Caches`, car dans un dossier synchronisé (Documents sur iCloud) macOS ajoute des attributs que la signature refuse.

## Banc d'essai

Pour rendre des fichiers en PNG sans rien installer :

```bash
swiftc -O Sources/*.swift Tools/render.swift -o /tmp/atelier-render
```

Puis `/tmp/atelier-render <dossier de sortie> <fichiers...>`.

Chaque image fait 600 × 600, nommée `0000.png`, `0001.png`, etc. ; le programme affiche `OK` avec le temps de rendu, ou `NON` si le fichier n'a pas pu être lu. Le dossier de sortie doit exister. Il n'y a pas de tests automatisés.

## Construire sans installer

```bash
python3 build.py
```

L'application est créée dans `~/Library/Caches/atelier-preview-build` (dossier effacé à chaque construction), pour l'architecture du Mac et macOS 14 au minimum.

## Pièges et limites

- Si un logiciel installé déclare son propre type pour l'une de ces extensions, le sien reste prioritaire et l'aperçu d'Atelier Preview peut ne pas être appelé pour ces fichiers. Seuls les types Bambu (3MF) et Khronos (GLB) sont pris en charge en plus.
- La pile d'un dossier dans le Dock peut garder l'icône de l'app par défaut (par exemple Inkscape pour un SVG) pour un fichier tout juste enregistré, alors que le Finder montre déjà sa vignette. Elle se met à jour au prochain changement dans le dossier. Vu avec un SVG, que macOS gère sans Atelier Preview.
- Après une mise à jour, d'anciennes icônes peuvent rester tant que le Finder n'est pas relancé et le cache Quick Look vidé.
- Les rendus sont des aperçus : ils ne remplacent pas le contrôle dans le logiciel d'origine avant de graver ou d'imprimer.
