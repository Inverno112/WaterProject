// Rayos de luz bajo el agua (god rays) - Built-in Render Pipeline.
//
// Usa TUS causticas: lee _CausticsTex y _WaterBounds, que WaterSimControl ya publica
// como globales. Asi cada rayo cae justo sobre la mancha de luz del suelo
// (UnderwaterReceiver) y se mueve cuando haces olas.
//
// Va en un Cube con el script WaterGodRays.cs, que lo coloca y escala para que
// llene el agua: cara de arriba = superficie, cara de abajo = fondo (waterDepth).
//
// LA IDEA
//  Para cada pixel caminamos por la linea de vista DENTRO del agua. En cada punto
//  preguntamos "cuanta luz del sol llega aqui?" y lo sumamos. La respuesta sale de
//  seguir al sol (ya doblado por el agua) hasta el fondo y leer la caustica ahi:
//  todos los puntos de la misma columna diagonal leen la misma mancha, y por eso
//  una mancha brillante se ve como un rayo.
Shader "Custom/WaterGodRays"
{
    Properties
    {
        [HDR] _RayColor ("Color de los rayos", Color) = (1, 0.97, 0.85, 1)
        _Density ("Densidad (brillo)", Range(0, 2)) = 0.3
        _Steps ("Pasos del raymarch", Range(8, 64)) = 32
        // Cuanto absorbe el agua por metro en cada canal. El rojo muere primero,
        // por eso el agua profunda se ve azul/verde.
        _Extinction ("Absorcion por metro (RGB)", Vector) = (0.45, 0.07, 0.04, 0)
        // 0 = la luz se dispersa igual en todas direcciones.
        // ~0.6 = mucho mas fuerte cuando miras hacia el sol, como en la vida real.
        _Anisotropy ("Anisotropia (g)", Range(0, 0.95)) = 0.6
    }

    SubShader
    {
        Tags { "RenderType"="Transparent" "Queue"="Transparent+100" "IgnoreProjector"="True" }

        Pass
        {
            // ForwardBase: asi Unity nos da la direccion y el color del sol
            // (_WorldSpaceLightPos0 y _LightColor0).
            Tags { "LightMode"="ForwardBase" }

            Blend One One   // aditivo: los rayos SUMAN luz a lo que ya hay
            ZWrite Off
            ZTest Always    // la oclusion contra objetos la hacemos a mano con la depth texture
            Cull Front      // caras de atras: funciona tambien con la camara DENTRO del cubo

            CGPROGRAM
            #pragma vertex vert
            #pragma fragment frag
            #pragma target 3.5

            #include "UnityCG.cginc"
            #include "Lighting.cginc" // _LightColor0

            #define MAX_STEPS 64
            #define IOR_WATER 1.333

            UNITY_DECLARE_DEPTH_TEXTURE(_CameraDepthTexture);

            // Globales de WaterSimControl
            sampler2D _CausticsTex;
            float4 _WaterBounds; // x = posX, y = posZ, z = tamano del plano, w = altura Y del agua

            float4 _RayColor;
            float  _Density;
            float  _Steps;
            float4 _Extinction;
            float  _Anisotropy;

            struct appdata { float4 vertex : POSITION; };
            struct v2f
            {
                float4 pos       : SV_POSITION;
                float3 worldPos  : TEXCOORD0;
                float4 screenPos : TEXCOORD1;
            };

            v2f vert(appdata v)
            {
                v2f o;
                o.pos = UnityObjectToClipPos(v.vertex);
                o.worldPos = mul(unity_ObjectToWorld, v.vertex).xyz;
                o.screenPos = ComputeScreenPos(o.pos);
                return o;
            }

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

            // Numero "aleatorio" estable por pixel en [0,1). Desplaza un poco el inicio
            // de la marcha en cada pixel: cambia las bandas feas (por usar pocos pasos)
            // por un ruido fino que el ojo casi no nota.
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

            // Lee TU textura de causticas en una posicion del mundo (misma cuenta que
            // UnderwaterReceiver, para que rayos y suelo coincidan).
            float SampleCaustics(float2 worldXZ)
            {
                float halfSize = _WaterBounds.z * 0.5;
                float2 uv = (worldXZ - _WaterBounds.xy + halfSize) / _WaterBounds.z;
                if (any(uv < 0.0) || any(uv > 1.0)) return 0.0;
                // tex2Dlod y no tex2D: dentro de un bucle dinamico no hay derivadas para elegir mip.
                return tex2Dlod(_CausticsTex, float4(uv, 0, 0)).r;
            }

            float4 frag(v2f i) : SV_Target
            {
                // 1) La linea de vista: desde la camara, pasando por este pixel.
                float3 ro = _WorldSpaceCameraPos;
                float3 rd = normalize(i.worldPos - ro);

                // 2) Que tramo de esa linea esta DENTRO del cubo de agua.
                //    En espacio del objeto el cubo de Unity va de -0.5 a 0.5.
                //    rdOS NO se normaliza: asi 't' sigue midiendo metros del mundo.
                float3 roOS = mul(unity_WorldToObject, float4(ro, 1.0)).xyz;
                float3 rdOS = mul((float3x3)unity_WorldToObject, rd);
                float2 hit = IntersectBox(roOS, rdOS, -0.5, 0.5);
                float tStart = max(hit.x, 0.0); // si la camara esta dentro, empezamos en ella
                float tEnd = hit.y;

                // 3) Cortar donde haya un objeto solido (suelo, rocas...): depth texture.
                //    La depth da distancia "hacia delante"; la pasamos a distancia a lo largo del rayo.
                float2 screenUV = i.screenPos.xy / i.screenPos.w;
                float sceneEye = LinearEyeDepth(SAMPLE_DEPTH_TEXTURE(_CameraDepthTexture, screenUV));
                float3 camForward = -UNITY_MATRIX_V[2].xyz;
                tEnd = min(tEnd, sceneEye / max(dot(rd, camForward), 1e-4));
                if (tEnd <= tStart) return 0;

                // 4) El sol, y como se DOBLA al entrar al agua (ley de Snell).
                float3 toSun = normalize(_WorldSpaceLightPos0.xyz); // directional: es una direccion
                if (toSun.y <= 0.01) return 0;                      // sol bajo el horizonte
                float3 sunInWater = refract(-toSun, float3(0, 1, 0), 1.0 / IOR_WATER); // apunta hacia ABAJO
                float sunDown = max(-sunInWater.y, 0.05);

                float surfaceY = mul(unity_ObjectToWorld, float4(0,  0.5, 0, 1)).y; // cara de arriba
                float floorY   = mul(unity_ObjectToWorld, float4(0, -0.5, 0, 1)).y; // cara de abajo

                // El angulo entre luz y vista es el mismo en todo el rayo: se calcula una vez.
                float phase = PhaseHG(dot(sunInWater, -rd), _Anisotropy);

                int steps = clamp((int)_Steps, 1, MAX_STEPS);
                float stepLen = (tEnd - tStart) / steps;
                float jitter = InterleavedGradientNoise(i.pos.xy);

                float3 sum = 0;
                [loop]
                for (int s = 0; s < steps; s++)
                {
                    float t = tStart + (s + jitter) * stepLen;
                    float3 p = ro + rd * t; // punto actual dentro del agua

                    // a) Seguimos al sol desde p hacia ABAJO hasta el fondo y leemos la caustica ahi.
                    //    Es la misma mancha que ve UnderwaterReceiver, asi que el rayo cae encima de ella.
                    float3 floorHit = p + sunInWater * ((p.y - floorY) / sunDown);
                    float caustic = SampleCaustics(floorHit.xz);

                    // b) Absorcion (Beer-Lambert): la luz se apaga al bajar desde la superficie
                    //    hasta p (en diagonal) y otra vez al viajar desde p hasta tu ojo.
                    float lightPath = max(surfaceY - p.y, 0.0) / sunDown;
                    float viewPath = t - tStart;
                    float3 transmittance = exp(-_Extinction.rgb * (lightPath + viewPath));

                    sum += caustic * transmittance;
                }

                // 5) Suma * largo del paso = integral aproximada. Luego color del sol y fase.
                float3 col = sum * stepLen * _Density * phase * _RayColor.rgb * _LightColor0.rgb;
                return float4(col, 1.0);
            }
            ENDCG
        }
    }
}
