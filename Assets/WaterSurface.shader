Shader "Custom/WaterSurface"
{
    Properties
    {
        _WaterTex ("Water Simulation Texture", 2D) = "black" {}
        _HeightScale ("Wave Height Scale", Range(0.0, 2.0)) = 0.5
        _RefractionStrength ("Refraction Distortion", Range(0.0, 0.5)) = 0.08
        _ShallowColor ("Shallow Water Tint", Color) = (0.7, 0.95, 1.0, 1.0)
        _DeepColor ("Deep Water Tint", Color) = (0.1, 0.45, 0.65, 1.0)
        _Shininess ("Specular Shininess", Range(10, 500)) = 200.0
    }

    SubShader
    {
        Tags { "Queue"="Transparent" "RenderType"="Transparent" }
        LOD 200

        // Captura lo que se ha renderizado detrás del agua para hacer la refracción
        GrabPass { "_BackgroundTexture" }

        Pass
        {
            Cull Off // Permite ver el agua tanto desde arriba como desde abajo

            CGPROGRAM
            #pragma vertex vert
            #pragma fragment frag
            #pragma target 3.0 // Necesario para tex2Dlod en el vertex shader

            #include "UnityCG.cginc"
            #include "Lighting.cginc"

            struct appdata
            {
                float4 vertex : POSITION;
                float2 uv : TEXCOORD0;
            };

            struct v2f
            {
                float4 pos : SV_POSITION;
                float2 uv : TEXCOORD0;
                float4 grabPos : TEXCOORD1;
                float3 worldPos : TEXCOORD2;
            };

            sampler2D _WaterTex;
            sampler2D _BackgroundTexture;
            float _HeightScale;
            float _RefractionStrength;
            float4 _ShallowColor;
            float4 _DeepColor;
            float _Shininess;

            v2f vert (appdata v)
            {
                v2f o;

                // 1. Leer altura de la simulación en el Vertex Shader (canal R)
                float4 info = tex2Dlod(_WaterTex, float4(v.uv, 0, 0));
                v.vertex.y += info.r * _HeightScale;//guarda la altura en R
                
                //Clip Pos es la transformación de la posición del vértice 
                //a coordenadas de pantalla
                //en openGL la matriz= projection * view * model
                o.pos = UnityObjectToClipPos(v.vertex);
                //guarda la posición de la textura para el fragment shader
                o.uv = v.uv;
                //toma la posición de la cámara y la transforma a coordenadas de pantalla
                o.grabPos = ComputeGrabScreenPos(o.pos);

                o.worldPos = mul(unity_ObjectToWorld, v.vertex).xyz;

                return o;
            }

            fixed4 frag (v2f i) : SV_Target
            {
                // 2. Leer normales guardadas en los canales B (X) y A (Z)
                float4 info = tex2D(_WaterTex, i.uv);
                float3 normal = normalize(float3(info.b, sqrt(max(0.0, 1.0 - dot(info.ba, info.ba))), info.a));

                // Vector desde la superficie hacia la cámara
                float3 viewDir = normalize(_WorldSpaceCameraPos - i.worldPos);

                // 3. REFRACCIÓN (distorsionar el fondo capturado por GrabPass)
                float2 grabUV = i.grabPos.xy / i.grabPos.w;

                // Usar las componentes X y Z de la normal para desplazar los píxeles del fondo
                float2 distortion = normal.xz * _RefractionStrength;
                float3 refractionColor = tex2D(_BackgroundTexture, grabUV + distortion).rgb;
                refractionColor *= _ShallowColor.rgb;

                // 4. REFLEXIÓN (muestrear el Skybox de Unity según el ángulo de rebote)
                float3 reflDir = reflect(-viewDir, normal);
                float4 skyData = UNITY_SAMPLE_TEXCUBE(unity_SpecCube0, reflDir);
                float3 reflectionColor = DecodeHDR(skyData, unity_SpecCube0_HDR);

                // 5. EFECTO FRESNEL (más transparente al mirar hacia abajo, más espejo en ángulos rasantes)
                float fresnel = 0.02 + 0.98 * pow(1.0 - saturate(dot(viewDir, normal)), 5.0);

                // Mezclar refracción y reflexión
                float3 waterColor = lerp(refractionColor, reflectionColor, fresnel);

                // 6. BRILLO ESPECULAR DEL SOL (Directional Light principal)
                float3 lightDir = normalize(_WorldSpaceLightPos0.xyz);
                float3 halfDir = normalize(lightDir + viewDir);
                float spec = pow(max(0.0, dot(normal, halfDir)), _Shininess);
                waterColor += _LightColor0.rgb * spec * 1.5;

                return float4(waterColor, 1.0);
            }
            ENDCG
        }
    }
}
