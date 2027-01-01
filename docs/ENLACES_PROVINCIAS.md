# Webs de guardias por provincia

Catálogo: `app/assets/provincias.json` y `app/assets/enlaces_poblacion.json`. Las 46 provincias con `modo: "enlace"` se comprobaron en navegador real el 01/01/2027 (una petición cada vez, >2 s entre peticiones, revisando avisos legales, teléfonos y tres poblaciones en las candidatas directas). Los teléfonos proceden de la web del colegio o del [directorio del Consejo General](https://www.farmaceuticos.com/el-consejo-general/consejo-general/colegios-farmaceuticos/).

Clases de enlace (`clase_enlace`):
- **A · Directo:** la dirección admite la población (o la fecha para toda la provincia, en Soria) y abre sus guardias. En la vista «Ahora», las plataformas que admiten fecha (Consejo General, Lleida, Soria, Teruel y Valencia) ofrecen dos botones (la que empieza hoy y la que empezó ayer, destacando primero la de ayer entre las 00:00 y las 10:00 hora local) y un aviso de cambio de turno; Tarragona no admite fecha en la URL y muestra un solo botón con el aviso. Al elegir día («Hoy», «Mañana», «Pasado» o calendario), las webs con fecha abren ese día concreto, Tarragona avisa de que enseña la guardia de hoy y el resto indica «Elige el día `<fecha>` en la web del colegio».
- **B · Buscador:** hay que escribir o elegir la población en la página.
- **C · PDF:** publica PDFs por población o zona; solo se enlaza el PDF si su URL es estable y vigente (en Palencia y Segovia no lo son, así que se abre la página del colegio).
- **D · Portada:** el aviso legal del colegio exige enlazar únicamente a la página principal.
- **E · Incidencia / CAPTCHA / averiada:** exige CAPTCHA, muestra error/acceso privado o no responde.

| INE | Provincia | Modo | Clase | Dirección base | HTTP | Nota |
|---|---|---|---|---|---|---|
| 01 | Araba/Álava | enlace | D | https://cofalava.org/ | 200 | portada, por su aviso legal |
| 02 | Albacete | enlace | B | https://farmaciasdeguardia.cofcam.es/ | 200 | buscador del COFCAM |
| 03 | Alicante/Alacant | datos | — | https://cofalicante.com/farmacias-de-guardia/ | 200 | turnos en la app |
| 04 | Almería | enlace | D | https://www.cofalmeria.com/ | 200 | portada, por su aviso legal |
| 05 | Ávila | enlace | E | https://farmaciasguardia.farmaceuticos.com/web_guardias/publico/Provincia_pNew.asp?id=05 | 200 | CGCOF devuelve «Datos no disponibles» el 01/01/2027 |
| 06 | Badajoz | enlace | A | https://farmaciasguardia.farmaceuticos.com/web_guardias/publico/Provincia_pNew.asp?id=06 | 200 | directo CGCOF (`Guardias.asp` + `vpoblacion` + fecha) |
| 07 | Illes Balears | datos | — | https://www.cofib.es/es/llistat_guardies.aspx | 200 | turnos en la app |
| 08 | Barcelona | enlace | B | https://www.farmaguia.net/desktop/ca | 200 | buscador Farmaguia |
| 09 | Burgos | enlace | A | https://farmaciasguardia.farmaceuticos.com/web_guardias/publico/Provincia_pNew.asp?id=09 | 200 | directo CGCOF (`Guardias.asp` + `vpoblacion` + fecha) |
| 10 | Cáceres | enlace | D | https://cofcaceres.es/ | 200 | portada, por su aviso legal |
| 11 | Cádiz | enlace | B | https://www.cofcadiz.es/farmacias-de-guardia/ | 200 | buscador JS |
| 12 | Castellón/Castelló | enlace | B | https://www.cofcastellon.org/farmaciasGuardia.jsp | 200 | buscador AJAX (ignora parámetros GET) |
| 13 | Ciudad Real | enlace | B | https://www.cofciudadreal.com/buscador-farmacias-de-guardia/ | 200 | buscador POST/JS |
| 14 | Córdoba | enlace | D | https://www.cofco.org/ | 200 | portada, por su aviso legal |
| 15 | A Coruña | enlace | B | https://www.cofc.es/farmacia/index | 200 | buscador POST |
| 16 | Cuenca | enlace | B | https://farmaciasdeguardia.cofcam.es/ | 200 | buscador del COFCAM |
| 17 | Girona | enlace | E | https://www.cofgi.org/farmacies/farmacies-de-guardia | 200 | exige reCAPTCHA al consultar |
| 18 | Granada | enlace | B | https://www.cofgranada.com/Paginas/Farmacias_Guardia.asp | 200 | buscador POST/JS |
| 19 | Guadalajara | enlace | B | https://farmaciasdeguardia.cofcam.es/ | 200 | buscador del COFCAM |
| 20 | Gipuzkoa | enlace | D | https://www.cofgipuzkoa.eus/ | 200 | portada, por su aviso legal |
| 21 | Huelva | enlace | D | https://cofhuelva.org/ | 200 | portada, por su aviso legal |
| 22 | Huesca | enlace | D | https://www.cofhuesca.com/ | 200 | portada, por su aviso legal |
| 23 | Jaén | enlace | D | https://www.farmaceuticosdejaen.es/ | 200 | portada, por su aviso legal |
| 24 | León | enlace | B | https://www.cofleon.es/index.php/farmacias-de-guardia/ | 200 | buscador POST por zona |
| 25 | Lleida | enlace | A | https://www.coflleida.cat/cat/farmacies/farmacies.asp | 200 | directo (`Detall=Calendari&IdZona=&Any=&Mes=&Dia=`) |
| 26 | La Rioja | enlace | D | https://farmaceuticosdelarioja.es/ | 200 | portada, por su aviso legal |
| 27 | Lugo | enlace | E | https://www.coflugo.org/ | 200 | portada por aviso legal; el buscador exige reCAPTCHA |
| 28 | Madrid | parcial | — | https://www.cofm.es/es/buscador-de-farmacias/ | 200 | turnos en la app: Madrid capital |
| 29 | Málaga | enlace | A | https://farmaciasguardia.farmaceuticos.com/web_guardias/publico/Provincia_pNew.asp?id=29 | 200 | directo CGCOF (`vpoblacion`; Málaga capital `vzona=29000001`) |
| 30 | Murcia | parcial | — | https://guardias.cofrm.com/ | 200 | casi toda la Región (sin Puerto Lumbreras y Caravaca del 1/7 al 30/12/2027) |
| 31 | Navarra | datos | — | https://administracionelectronica.navarra.es/FarmaciasGuardia/ | 200 | turnos en la app |
| 32 | Ourense | enlace | D | https://www.cofourense.es/ | 200 | portada, por su aviso legal |
| 33 | Asturias | enlace | B | https://www.farmasturias.org/GESCOF/cms/Guardias/FarmaciaBuscar.asp?IdMenu=355 | 200 | buscador POST |
| 34 | Palencia | enlace | C | https://www.cofpalencia.org/PUBLICO/CALENDARIOS%20DE%20GUARDIA/menu_calendarios_guardia.htm | 200 | PDFs semanales/mensuales sin URL estable; abre la página del colegio |
| 35 | Las Palmas | enlace | B | https://www.coflaspalmas.es/es/buscador-de-farmacias/?activo_guardias=on | 200 | buscador JS |
| 36 | Pontevedra | enlace | E | https://cofpo.org/ | 200 | portada por aviso legal; el buscador usa reCAPTCHA |
| 37 | Salamanca | enlace | A | https://farmaciasguardia.farmaceuticos.com/web_guardias/publico/Provincia_pNew.asp?id=37 | 200 | directo CGCOF (`Guardias.asp` + `vpoblacion` + fecha) |
| 38 | Santa Cruz de Tenerife | enlace | D | https://www.coftenerife.es/ | 200 | portada, por su aviso legal |
| 39 | Cantabria | datos | — | https://cofcantabria.org/cofguardiasclient/ | 200 | turnos en la app |
| 40 | Segovia | enlace | C | https://cofsegovia.com/farmacias-de-guardia/ | 200 | PDFs con año 2026; abre la página del colegio |
| 41 | Sevilla | enlace | E | https://www.farmaceuticosdesevilla.es/ciudadanos/utilidades/localizador-de-farmacias/ | 200 | iframes sin datos / redirigen al Área Colegiado |
| 42 | Soria | enlace | A | https://www.cofsoria.es/ciudadanos/farmacias-de-guardia/ | 200 | directo por fecha (`?dia=&mes=&anio=`), toda la provincia en una página |
| 43 | Tarragona | enlace | A | https://www.coft.cat/font/guardies.php | 200 | directo (`gpobles.php?CODI=`) |
| 44 | Teruel | enlace | A | https://www.cofteruel.org/ciudadanos/listado-de-farmacias/ | 200 | directo (`?gl=0&localidad=&guardia=1&fecha=`) |
| 45 | Toledo | enlace | B | https://farmaciasdeguardia.cofcam.es/ | 200 | buscador del COFCAM |
| 46 | Valencia/València | enlace | A | https://www.micof.es/ver/124/?buscarGuardia=1&buscarCp= | 200 | directo (`?buscarLocalidadCp=&buscarGuardia=1&buscarFecha=`) |
| 47 | Valladolid | enlace | B | https://ciudadanos.farmaceuticosdevalladolid.es/FarmaciasGuardia.aspx | 200 | buscador ASP.NET POST |
| 48 | Bizkaia | enlace | E | https://www.cofbizkaia.eus/farmacia_de_guardia/ | — | averiada el 01/01/2027 (bucle TLS / timeout) |
| 49 | Zamora | enlace | B | https://cofzamora.es/ | 200 | portada con guardias en vivo + enlace «Ver mes completo» |
| 50 | Zaragoza | parcial | — | https://farmaciasguardia.farmaceuticos.com/web_guardias/publico/Provincia_pNew.asp?id=50 | 200 | turnos en la app: Zaragoza capital |
| 51 | Ceuta | enlace | E | https://cofceuta.com/farmacias-de-guardia/ | 200 | widget de mapa vacío sin resultados el 01/01/2027 |
| 52 | Melilla | enlace | A | https://farmaciasguardia.farmaceuticos.com/web_guardias/publico/Provincia_pNew.asp?id=52 | 200 | directo CGCOF (`Guardias.asp` + `vpoblacion=52000019` + fecha) |
