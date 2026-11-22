Shader "Unlit/WaterSim"
{
    Properties
    {
        _MainTex ("Texture", 2D) = "white" {}
    }
    SubShader
    {        
        Cull Off ZWrite Off ZTest Always
        
        //Drop of water
        //sólo va a ser llamado en una situación específica, ej un objeto
        //lo llama en un punto. llenando los datos.
        //sólo permite un drop por frame, si se quieren varios drops,
        
        Pass
        {
            CGPROGRAM
            #pragma vertex vert_img
            #pragma fragment frag
            #include "UnityCG.cginc"

            sampler2D _MainTex;
            float2 _Center;
            float _Radius;
            float _Strength;

            float4 frag(v2f_img i) : SV_Target
            {
                float4 info = tex2D(_MainTex, i.uv);

                float drop = max(0.0, 1.0 - length(_Center - i.uv) / _Radius);
                drop = 0.5 - cos(drop * UNITY_PI) * 0.5;   

                info.r += drop * _Strength;
                return info;
            }
            ENDCG
        }    

        //water ripple propagation
        Pass
        {
            CGPROGRAM
            #pragma vertex vert_img
            #pragma fragment frag
            #include "UnityCG.cginc"


            sampler2D _MainTex;
            float4 _MainTex_TexelSize;// (1/width, 1/height, width, height)

            float4 frag(v2f_img i) : SV_Target
            //toma i que es la informacion de la textura y devuelve un color
            //SV_Target es un semantic que indica que el valor devuelto 
            //es el color final del pixel
            {
                float4 info = tex2D(_MainTex, i.uv);
                float2 dx = float2(_MainTex_TexelSize.x, 0);
                float2 dy = float2(0, _MainTex_TexelSize.y);

                float average = (tex2D(_MainTex, i.uv + dx) + 
                                tex2D(_MainTex, i.uv - dx) +
                                tex2D(_MainTex, i.uv + dy) + 
                                tex2D(_MainTex, i.uv - dy)
                                ) * 0.25;//para obtener el promedio de los vecinos

                //actualizar velocidad (canal G) y altura (canal R)
                info.g += (average.r - info.r) * 0.5;
                info.g *= 0.99; //amortiguamiento
                info.r += info.g;

                return info;
            }
            ENDCG
        }

        //Cálculo de normales
        Pass
        {
            CGPROGRAM
            #pragma vertex vert_img
            #pragma fragment frag
            #include "UnityCG.cginc"

            sampler2D _MainTex;
            float4 _MainTex_TexelSize;

            float4 frag(v2f_img i) : SV_Target
            {
                float4 info = tex2D(_MainTex, i.uv);
                float2 dx = float2(_MainTex_TexelSize.x, 0);
                float2 dy = float2(0, _MainTex_TexelSize.y);

                float hRight = tex2D(_MainTex, i.uv + dx).r;
                float hUp = tex2D(_MainTex, i.uv + dy).r;

                //guardamos X, Z en los canales B y A
                float3 normal = normalize(float3(info.r - hRight, 1.0, info.r - hUp));
                info.ba =normal.xz;
                return info;
            }
            ENDCG
        }
    }
}
