// Rayos de luz bajo el agua como POSTPROCESADO - Built-in Render Pipeline.
// Lo usa WaterGodRaysPost.cs (en la camara). No hace falta crear un material.
//
// Dos efectos, se elige en el script (campo Effect, o la tecla G en Play):
//
// VOLUMETRICO (pase 0): por cada pixel recorre la linea de vista dentro del agua
//         y suma la luz que la cruza, leyendo TU _CausticsTex. Trabaja en 3D.
// RADIAL CLASICO (pases 2 y 3): el efecto de GPU Gems 3 / visualcomputing.github.io.
//         Se queda con lo brillante de la imagen (pase 2) y lo arrastra en linea recta
//         hacia el sol en pantalla (pase 3). Trabaja solo en 2D, sobre la imagen.
//
// Pase 1 (los dos efectos): suaviza un poco los rayos y los SUMA sobre la imagen.
Shader "Custom/WaterGodRaysPost"
{
    Properties
    {
        _MainTex ("", 2D) = "black" {}
    }

    SubShader
    {
        Cull Off ZWrite Off ZTest Always

        CGINCLUDE
        #include "UnityCG.cginc"

        #define MAX_STEPS 64
        #define IOR_WATER 1.333

        sampler2D _MainTex;
        float4 _MainTex_TexelSize;
        UNITY_DECLARE_DEPTH_TEXTURE(_CameraDepthTexture);

        // Globales de WaterSimControl
        sampler2D _CausticsTex;
        float4 _WaterBounds; // x = posX, y = posZ, z = tamano del plano, w = altura Y del agua

        // Camara (desde WaterGodRaysPost.cs). Ver la explicacion en reconstruir la linea de vista.
        float4 _CamPos;
        float4 _CamRight;   // camera.right * tan(fovX/2)
        float4 _CamUp;      // camera.up    * tan(fovY/2)
        float4 _CamForward; // camera.forward

        // Agua y sol
        float4 _BoxMin;     // esquina de abajo del volumen de agua (mundo)
        float4 _BoxMax;     // esquina de arriba (y = superficie)
        float4 _SunDir;     // direccion HACIA el sol
        float4 _SunColor;   // color * intensidad, ya en el espacio de color correcto

        // Ajustes
        float4 _RayColor;
        float  _Density;
        float  _Steps;
        float4 _Extinction;
        float  _Anisotropy;

        sampler2D _GodRayTex;
        float4 _GodRayTex_TexelSize;

        // Radial clasico
        #define MAX_RADIAL_SAMPLES 128
        float4 _LightScreenPos;  // xy = el sol en pantalla (0..1), puede estar fuera de la pantalla
        float  _LightDotView;    // dot(camara.forward, direccion al sol): 1 = mirando al sol
        float  _RadialSamples;
        float  _RadialDensity;
        float  _RadialWeight;
        float  _RadialDecay;
        float  _RadialExposure;
        float  _BrightThreshold;

        // Donde entra y sale una linea (ro + rd*t) de una caja alineada a los ejes.
        // Devuelve (tEntrada, tSalida). Si tSalida < tEntrada, no la toca.
        float2 IntersectBox(float3 ro, float3 rd, float3 bmin, float3 bmax)
        {
            float3 inv = 1.0 / rd;
            float3 t0 = (bmin - ro) * inv;
            float3 t1 = (bmax - ro) * inv;
            float3 tmin = min(t0, t1);
            float3 tmax = max(t0, t1);
            return float2(max(max(tmin.x, tmin.y), tmin.z),
                          min(min(tmax.x, tmax.y), tmax.z));
        }

        // Numero "aleatorio" estable por pixel en [0,1). Desplaza el inicio de la marcha
        // en cada pixel: cambia las bandas (por usar pocos pasos) por un ruido fino.
        float InterleavedGradientNoise(float2 pixel)
        {
            return frac(52.9829189 * frac(dot(pixel, float2(0.06711056, 0.00583715))));
        }

        // Henyey-Greenstein: cuanta luz se desvia hacia tu ojo segun el angulo
        // entre la direccion de la luz y la direccion de vista.
        float PhaseHG(float cosTheta, float g)
        {
            float g2 = g * g;
            float denom = 1.0 + g2 - 2.0 * g * cosTheta;
            return (1.0 - g2) / (4.0 * UNITY_PI * denom * sqrt(denom));
        }

        // Lee TU textura de causticas en una posicion del mundo (misma cuenta que UnderwaterReceiver).
        float SampleCaustics(float2 worldXZ)
        {
            float halfSize = _WaterBounds.z * 0.5;
            float2 uv = (worldXZ - _WaterBounds.xy + halfSize) / _WaterBounds.z;
            if (any(uv < 0.0) || any(uv > 1.0)) return 0.0;
            // tex2Dlod y no tex2D: dentro de un bucle dinamico no hay derivadas para elegir mip.
            return tex2Dlod(_CausticsTex, float4(uv, 0, 0)).r;
        }
        ENDCG

        // ---- Pase 0: raymarch -------------------------------------------------------------
        Pass
        {
            CGPROGRAM
            #pragma vertex vert_img
            #pragma fragment fragRays
            #pragma target 3.5

            float4 fragRays(v2f_img i) : SV_Target
            {
                // 1) RECONSTRUIR LA LINEA DE VISTA de este pixel (deshacer la proyeccion).
                //    uv va de 0 a 1 en pantalla; ndc de -1 a 1 (centro de la pantalla = 0).
                //    'ray' es el punto del mundo que este pixel ve a 1 unidad de profundidad,
                //    medido desde la camara: avanzar 1 hacia delante y desplazarse ndc*tan(fov/2)
                //    hacia la derecha y hacia arriba.
                float2 ndc = i.uv * 2.0 - 1.0;
                float3 ray = _CamForward.xyz + ndc.x * _CamRight.xyz + ndc.y * _CamUp.xyz;

                // 2) HASTA DONDE LLEGA: la depth texture guarda la profundidad (a lo largo de
                //    'forward') de lo que ve el pixel. Como 'ray' tiene profundidad 1, el punto
                //    visible es camPos + ray * eyeDepth, y su distancia es eyeDepth * |ray|.
                float eyeDepth = LinearEyeDepth(SAMPLE_DEPTH_TEXTURE(_CameraDepthTexture, i.uv));
                float rayLen = length(ray);
                float sceneDist = eyeDepth * rayLen;

                float3 ro = _CamPos.xyz;
                float3 rd = ray / rayLen;

                // 3) Que tramo de la linea esta DENTRO del agua (la caja del agua),
                //    cortado donde la linea choca con el suelo o un objeto.
                float2 hit = IntersectBox(ro, rd, _BoxMin.xyz, _BoxMax.xyz);
                float tStart = max(hit.x, 0.0); // camara bajo el agua: empezamos en ella
                float tEnd = min(hit.y, sceneDist);
                if (tEnd <= tStart) return 0;   // este pixel no mira a traves de agua

                // 4) El sol doblado por el agua (ley de Snell). Apunta hacia ABAJO.
                float3 toSun = normalize(_SunDir.xyz);
                if (toSun.y <= 0.01) return 0;
                float3 sunInWater = refract(-toSun, float3(0, 1, 0), 1.0 / IOR_WATER);
                float sunDown = max(-sunInWater.y, 0.05);

                float surfaceY = _BoxMax.y;
                float floorY = _BoxMin.y;
                float phase = PhaseHG(dot(sunInWater, -rd), _Anisotropy);

                int steps = clamp((int)_Steps, 1, MAX_STEPS);
                float stepLen = (tEnd - tStart) / steps;
                float jitter = InterleavedGradientNoise(i.pos.xy);

                // 5) EL BUCLE: muchos puntos p a lo largo de la linea de vista.
                //    Para CADA p leemos la caustica en un sitio DISTINTO del suelo: donde
                //    termina la luz que pasa por p. Eso es lo que forma columnas (rayos).
                float3 sum = 0;
                [loop]
                for (int s = 0; s < steps; s++)
                {
                    float t = tStart + (s + jitter) * stepLen;
                    float3 p = ro + rd * t;

                    float3 floorHit = p + sunInWater * ((p.y - floorY) / sunDown);
                    float caustic = SampleCaustics(floorHit.xz);

                    float lightPath = max(surfaceY - p.y, 0.0) / sunDown; // sol -> p
                    float viewPath = t - tStart;                          // p -> ojo
                    float3 transmittance = exp(-_Extinction.rgb * (lightPath + viewPath));

                    sum += caustic * transmittance;
                }

                float3 col = sum * stepLen * _Density * phase * _RayColor.rgb * _SunColor.rgb;
                return float4(col, 1.0);
            }
            ENDCG
        }

        // ---- Pase 1: suavizar y sumar sobre la imagen -------------------------------------
        Pass
        {
            CGPROGRAM
            #pragma vertex vert_img
            #pragma fragment fragComposite

            float4 fragComposite(v2f_img i) : SV_Target
            {
                float4 scene = tex2D(_MainTex, i.uv);

                // Con antialiasing en DirectX, Unity a veces entrega la imagen de origen
                // volteada; las demas texturas hay que voltearlas igual.
                float2 uv = i.uv;
                #if UNITY_UV_STARTS_AT_TOP
                if (_MainTex_TexelSize.y < 0) uv.y = 1.0 - uv.y;
                #endif

                // Pequeno desenfoque (5 muestras) para tapar el ruido del jitter.
                float2 o = _GodRayTex_TexelSize.xy;
                float3 rays = tex2D(_GodRayTex, uv).rgb * 0.4
                            + (tex2D(_GodRayTex, uv + float2( o.x,  o.y)).rgb
                             + tex2D(_GodRayTex, uv + float2(-o.x,  o.y)).rgb
                             + tex2D(_GodRayTex, uv + float2( o.x, -o.y)).rgb
                             + tex2D(_GodRayTex, uv + float2(-o.x, -o.y)).rgb) * 0.15;

                return float4(scene.rgb + rays, scene.a);
            }
            ENDCG
        }

        // ---- Pase 2 (radial): quedarse solo con lo brillante ----------------------------
        // Lo que sobrevive aqui es lo que "emite" rayos: el cielo, la superficie vista
        // desde abajo, los reflejos. El ejemplo web usa la imagen entera (umbral 0).
        Pass
        {
            CGPROGRAM
            #pragma vertex vert_img
            #pragma fragment fragBright

            float4 fragBright(v2f_img i) : SV_Target
            {
                // Volteamos igual que el pase 1 para que esta textura quede orientada como
                // la de profundidad y como la posicion del sol que calcula el script.
                float2 uv = i.uv;
                #if UNITY_UV_STARTS_AT_TOP
                if (_MainTex_TexelSize.y < 0) uv.y = 1.0 - uv.y;
                #endif

                float3 c = tex2D(_MainTex, uv).rgb;
                float lum = dot(c, float3(0.3, 0.59, 0.11));
                float mask = (_BrightThreshold <= 0.0) ? 1.0 : saturate((lum - _BrightThreshold) * 4.0);
                return float4(c * mask, 1.0);
            }
            ENDCG
        }

        // ---- Pase 3 (radial): arrastrar lo brillante hacia el sol -----------------------
        // Para cada pixel caminamos EN PANTALLA desde el pixel hacia el sol y sumamos lo
        // brillante que encontramos. Un pixel cuya linea hacia el sol pasa por algo
        // brillante se ilumina: asi lo brillante se "estira" en rayos que salen del sol.
        Pass
        {
            CGPROGRAM
            #pragma vertex vert_img
            #pragma fragment fragRadial
            #pragma target 3.5

            float4 fragRadial(v2f_img i) : SV_Target
            {
                // De espaldas al sol no hay rayos (el script ya lo filtra; esto es por seguridad).
                if (_LightDotView <= 0.0) return 0;

                int samples = clamp((int)_RadialSamples, 1, MAX_RADIAL_SAMPLES);

                // Paso en pantalla: el tramo pixel -> sol, dividido en 'samples' pedazos.
                // Density > 1 hace que la caminata se pase del sol (rayos mas largos).
                float2 delta = (i.uv - _LightScreenPos.xy) * (_RadialDensity / samples);

                // Mismo truco que en el volumetrico: cada pixel empieza un poco corrido
                // para cambiar las bandas por ruido fino, que el pase 1 suaviza.
                float2 uv = i.uv - delta * InterleavedGradientNoise(i.pos.xy);

                float3 sum = 0;
                float decay = 1.0;
                [loop]
                for (int s = 0; s < samples; s++)
                {
                    uv -= delta;
                    sum += tex2Dlod(_MainTex, float4(uv, 0, 0)).rgb * (decay * _RadialWeight);
                    decay *= _RadialDecay; // cada muestra mas lejana pesa un poco menos
                }

                // Exposure normalizada por el numero de muestras, como en el ejemplo, y mas
                // fuerte cuanto mas de frente miras al sol.
                sum *= (_RadialExposure / samples) * _LightDotView;

                // El ejemplo suma solo el BRILLO (gris), no el color; luego le damos el color de los rayos.
                float lum = dot(sum, float3(0.3, 0.59, 0.11));
                return float4(lum * _RayColor.rgb, 1.0);
            }
            ENDCG
        }
    }
}
