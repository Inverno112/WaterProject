Shader "Custom/UnderwaterReceiver"
{
    Properties
    {
        _MainTex ("Albedo (RGB)", 2D) = "white" {}
        _Color ("Tint Color", Color) = (1,1,1,1)
    }
    SubShader
    {
        Tags { "RenderType"="Opaque" }
        LOD 200

        CGPROGRAM
        #pragma surface surf Lambert

        sampler2D _MainTex;
        sampler2D _CausticsTex;
        float4 _WaterBounds; // x = posX, y = posZ, z = tamaño del plano, w = altura Y del agua
        fixed4 _Color;

        struct Input
        {
            float2 uv_MainTex;
            float3 worldPos;
            float3 worldNormal;
        };

        void surf (Input IN, inout SurfaceOutput o)
        {
            fixed4 c = tex2D(_MainTex, IN.uv_MainTex) * _Color;
            o.Albedo = c.rgb;

            // Solo proyectar cáusticas si el píxel está DEBAJO de la altura del agua
            if (IN.worldPos.y < _WaterBounds.w)
            {
                // Convertir posición 3D del mundo a coordenadas UV (0 a 1) del plano de agua
                float halfSize = _WaterBounds.z * 0.5;
                float2 waterUV = (IN.worldPos.xz - _WaterBounds.xy + halfSize) / _WaterBounds.z;

                // Verificar que esté dentro de los límites del plano
                if (waterUV.x >= 0.0 && waterUV.x <= 1.0 &&
                    waterUV.y >= 0.0 && waterUV.y <= 1.0)
                {
                    float caustic = tex2D(_CausticsTex, waterUV).r;
                    
                    // Atenuar en caras que miran hacia abajo y según la dirección del sol
                    float upFactor = saturate(dot(IN.worldNormal, normalize(_WorldSpaceLightPos0.xyz)));
                    o.Emission = c.rgb * caustic * upFactor * _LightColor0.rgb;
                }
            }
        }
        ENDCG
    }
    FallBack "Diffuse"
}
