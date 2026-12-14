# Presentación · AZ America S926

Charla de 60 minutos sobre la ingeniería inversa del receptor y el port de Doom.

## Compilar

Requiere LuaLaTeX (por `fontspec` y `polyglossia`):

```bash
lualatex presentacion.tex
lualatex presentacion.tex
```

El PDF resultante es `presentacion.pdf` (51 diapositivas, 16:9).

## Estructura

- `presentacion.tex` — portada, hoja de ruta y orden de los bloques.
- `theme.tex` — tema visual, tipografías, cajas y plantillas de Beamer.
- `01_contexto.tex` … `08_backup.tex` — contenido por sección.
- `../fotos/` — fotos de hardware, UART, OSD y Doom usadas en las diapositivas.
