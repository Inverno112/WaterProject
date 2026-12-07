Shader "Custom/WaterCaustics"
{
    Properties
    {
        _MainTex ("Water Simulation Texture", 2D) = "black" {}
        _WaterDepth ("Water Depth", Float) = 2.0
        _CausticsIntensity ("Caustics Intensity", Range(0.0, 2.0)) = 0.6
    }
    SubShader
    {
        Cull Off ZWrite Off ZTest Always

        Pass
        {
            CGPROGRAM
            #pragma vertex vert
            #pragma fragment frag
            #pragma target 3.0
            #include "UnityCG.cginc"

            struct appdata
            {
                float4 vertex : POSITION;
                float2 uv : TEXCOORD0;
            };

            struct v2f
            {
                float4 pos : SV_POSITION;
                float2 uv : TEXCOORD0;
            };

            sampler2D _MainTex;
            float _WaterDepth;
            float _CausticsIntensity;
            float _PlaneSize;
            float4 _LightDir;

            v2f vert (appdata v)
            {
                v2f o;
                o.pos = UnityObjectToClipPos(v.vertex);
                o.uv = v.uv;
                return o;
            }

            // Calcula dónde golpea el rayo refractado en el fondo
            float2 RefractRay(float2 uv, float3 normal, float3 lightDir)
            {
                // Índice de refracción aire -> agua (1.0 / 1.333)
                float ior = 0.75;
                float3 refracted = refract(-lightDir, normal, ior);
                
                // Proyectar el rayo hacia abajo según la profundidad del agua
                float t = _WaterDepth / max(0.001, -refracted.y);
                float horizontalScale = max(0.001, _PlaneSize);
                return uv + refracted.xz * t / horizontalScale;
            }

            fixed4 frag (v2f i) : SV_Target
            {
                float4 info = tex2D(_MainTex, i.uv);
                float3 normal = normalize(float3(info.b, sqrt(max(0.0, 1.0 - dot(info.ba, info.ba))), info.a));
                
                // Dirección de la luz principal (Directional Light)
                float3 lightDir = normalize(_LightDir.xyz);

                // Posición original vs posición refractada en el suelo
                float2 oldPos = i.uv;
                float2 newPos = RefractRay(i.uv, normal, lightDir);

                // Truco de Evan Wallace: comparar el área antes y después de refractar usando derivadas de pantalla (ddx/ddy)
                // Derivadas de la posición original y la nueva
                float2 ox = ddx(oldPos), oy = ddy(oldPos);
                float2 nx = ddx(newPos), ny = ddy(newPos);
                
                float oldArea = abs(ox.x * oy.y - ox.y * oy.x);
                float newArea = abs(nx.x * ny.y - nx.y * ny.x);

                // Si newArea es más pequeña, los rayos se concentran -> luz brillante (cáustica)
                float caustic = clamp(oldArea / max(0.00001, newArea), 0.0, 3.0) * _CausticsIntensity;

                // Suavizar los bordes del plano para evitar cortes bruscos
                float2 edge = smoothstep(0.0, 0.05, i.uv);
                edge *= 1.0 - smoothstep(0.95, 1.0, i.uv);
                caustic *= edge.x * edge.y;

                return float4(caustic, caustic, caustic, 1.0);
            }
            ENDCG
        }
    }
}
