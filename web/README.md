# WERO Web

Versión web inicial de WERO. Se despliega como sitio estático mediante GitHub Pages.

## Funciones incluidas
- Catálogo TMDB: tendencias, películas y series populares.
- Búsqueda global de películas y series.
- Detalles y pósteres.
- Mi lista guardada en el navegador.
- Configuración local de TMDB Read Access Token, proveedor y plantilla de URL de reproducción.
- Reproductor integrado mediante iframe cuando el proveedor admite inserción.
- Diseño adaptable a móviles y escritorio.

## Configuración
1. Abre WERO y entra en Configuración.
2. Pega tu TMDB Read Access Token.
3. Opcionalmente añade la URL base de un proveedor al que tengas acceso autorizado.
4. Guarda para cargar el catálogo.

El token se guarda en localStorage del navegador y no se incluye en el repositorio. Para un lanzamiento público se recomienda mover las credenciales y cualquier autenticación a un backend seguro.

## Límites de esta primera versión
- La app iOS obtiene las URLs de reproducción a través de la lógica específica de su proveedor. Esa lógica debe portarse de forma explícita antes de poder iniciar el mismo título directamente desde el reproductor web; por ahora el botón abre la URL del proveedor configurado.
- Favoritos se guardan localmente en el navegador; no se sincronizan entre dispositivos.
- No incluye todavía cuentas, perfiles ni sincronización en la nube.

TMDB proporciona los metadatos. WERO no aloja películas ni series. Usa proveedores y contenido a los que tengas derecho de acceso.
