using UnityEngine;
using UnityEngine.InputSystem;

// Rayos de luz como postprocesado (Built-in), con dos efectos intercambiables:
//  - Volumetrico: rayos en 3D dentro del agua, a partir de tus causticas.
//  - Radial clasico: lo brillante de la imagen se arrastra hacia el sol en pantalla
//    (el efecto de GPU Gems 3 / visualcomputing.github.io/posteffects).
// Ponlo en la CAMARA, asigna el shader Custom/WaterGodRaysPost y tu objeto de agua.
// En Play, la tecla toggleKey cambia de efecto.
// No lo uses a la vez que el cubo de WaterGodRays: sumarias los rayos dos veces.
[RequireComponent(typeof(Camera))]
public class WaterGodRaysPost : MonoBehaviour
{
    public enum Effect { Ninguno, Volumetrico, RadialClasico }

    // Indices de los pases en WaterGodRaysPost.shader
    private const int PassVolumetric = 0;
    private const int PassComposite = 1;
    private const int PassBright = 2;
    private const int PassRadial = 3;

    private const float IorWater = 1.333f;

    public Shader shader;
    public WaterSimControl water;

    [Header("Efecto")]
    public Effect effect = Effect.Volumetrico;
    [Tooltip("Tecla para pasar al siguiente efecto en Play. None = desactivada.")]
    public Key toggleKey = Key.G;
    [ColorUsage(false, true)] public Color rayColor = new Color(1f, 0.97f, 0.85f);
    [Tooltip("Calcula los rayos a media resolucion: ~4 veces mas barato y mas suave.")]
    public bool halfResolution = true;

    [Header("Volumetrico")]
    [Range(0f, 2f)] public float density = 0.3f;
    [Range(8, 64)] public int steps = 32;
    [Tooltip("Absorcion del agua por metro en R, G, B. El rojo se apaga primero.")]
    public Vector3 extinction = new Vector3(0.45f, 0.07f, 0.04f);
    [Range(0f, 0.95f)] public float anisotropy = 0.6f;

    [Header("Radial clasico")]
    [Tooltip("Muestras por pixel a lo largo de la linea hacia el sol. El ejemplo web usa 255.")]
    [Range(16, 128)] public int radialSamples = 64;
    [Tooltip("Largo de los rayos. 1 = la caminata llega justo al sol.")]
    [Range(0f, 2f)] public float radialDensity = 1.25f;
    [Tooltip("Cuanto aporta cada muestra.")]
    [Range(0f, 20f)] public float radialWeight = 6f;
    [Tooltip("Cuanto pesa cada muestra respecto a la anterior. 1 = todas igual (como el ejemplo).")]
    [Range(0.9f, 1f)] public float radialDecay = 0.97f;
    [Tooltip("Brillo final de los rayos.")]
    [Range(0f, 2f)] public float radialExposure = 0.5f;
    [Tooltip("Solo lo que tenga mas brillo que esto emite rayos. 0 = toda la imagen (como el ejemplo).")]
    [Range(0f, 2f)] public float brightThreshold = 0.6f;
    [Tooltip("Bajo el agua, el sol se ve mas alto por la refraccion (ventana de Snell).")]
    public bool refractSunUnderwater = true;

    private Camera cam;
    private Material material;

    void OnEnable()
    {
        cam = GetComponent<Camera>();
        // En Built-in, _CameraDepthTexture solo existe si alguien la pide.
        cam.depthTextureMode |= DepthTextureMode.Depth;
    }

    void OnDisable()
    {
        if (material != null) Destroy(material);
        material = null;
    }

    void Update()
    {
        if (toggleKey != Key.None && Keyboard.current != null && Keyboard.current[toggleKey].wasPressedThisFrame)
        {
            effect = (Effect)(((int)effect + 1) % 3);
            Debug.Log($"WaterGodRaysPost: efecto = {effect}");
        }

        //camera movement W forward, A, D angle side side, S backward, Q up, E down
        //if shift not pressed moves camera, else rotates light
        if(Keyboard.current.leftShiftKey.isPressed || Keyboard.current.rightShiftKey.isPressed){
            if (Keyboard.current.aKey.isPressed)
            {
                RenderSettings.sun.transform.Rotate(Vector3.up, -Time.deltaTime * 50f);
            }
            if (Keyboard.current.dKey.isPressed)
            {
                RenderSettings.sun.transform.Rotate(Vector3.up, Time.deltaTime * 50f);
            }
            if(Keyboard.current.qKey.isPressed)
            {
               RenderSettings.sun.transform.Rotate(Vector3.right, -Time.deltaTime * 50f);
            }
            if(Keyboard.current.eKey.isPressed)
            {
                RenderSettings.sun.transform.Rotate(Vector3.right, Time.deltaTime * 50f);
            }
        }
        else//Else moves main light
        {
             if (Keyboard.current.wKey.isPressed)
            {
                transform.position += transform.forward * Time.deltaTime * 5f;
            }
            if (Keyboard.current.sKey.isPressed)
            {
                transform.position -= transform.forward * Time.deltaTime * 5f;
            }
            if (Keyboard.current.aKey.isPressed)
            {
                transform.Rotate(Vector3.up, -Time.deltaTime * 50f);
            }
            if (Keyboard.current.dKey.isPressed)
            {
                transform.Rotate(Vector3.up, Time.deltaTime * 50f);
            }
            //Q rotate up, E rotate down
            if (Keyboard.current.qKey.isPressed)
            {
                transform.Rotate(Vector3.right, -Time.deltaTime * 50f);
            }
            if (Keyboard.current.eKey.isPressed)
            {
                transform.Rotate(Vector3.right, Time.deltaTime * 50f);  
            }
        }

    }



    void OnRenderImage(RenderTexture source, RenderTexture destination)
    {
        Light sun = water != null && water.directionalLight != null ? water.directionalLight : RenderSettings.sun;
        if (effect == Effect.Ninguno || shader == null || water == null || sun == null)
        {
            Graphics.Blit(source, destination);
            return;
        }
        if (material == null) material = new Material(shader);

        // --- Comun a los dos efectos ---
        // SetVector no convierte colores, asi que pasamos a lineal a mano si el proyecto es Linear.
        bool linear = QualitySettings.activeColorSpace == ColorSpace.Linear;
        Color sunColor = (linear ? sun.color.linear : sun.color) * sun.intensity;
        Vector3 toSun = -sun.transform.forward;
        material.SetVector("_SunDir", toSun);
        material.SetVector("_SunColor", sunColor);
        material.SetColor("_RayColor", rayColor);

        GetWaterBox(out Vector3 boxMin, out Vector3 boxMax);

        int div = halfResolution ? 2 : 1;
        int w = Mathf.Max(1, source.width / div);
        int h = Mathf.Max(1, source.height / div);
        RenderTexture rays = RenderTexture.GetTemporary(w, h, 0, RenderTextureFormat.ARGBHalf);
        rays.filterMode = FilterMode.Bilinear;

        bool drawn = effect == Effect.Volumetrico
            ? RenderVolumetric(source, rays, boxMin, boxMax)
            : RenderRadial(source, rays, toSun, boxMin, boxMax);

        if (drawn)
        {
            material.SetTexture("_GodRayTex", rays);
            Graphics.Blit(source, destination, material, PassComposite);
        }
        else
        {
            Graphics.Blit(source, destination);
        }

        RenderTexture.ReleaseTemporary(rays);
    }

    // Rayos 3D dentro del agua (ver el pase 0 del shader).
    bool RenderVolumetric(RenderTexture source, RenderTexture rays, Vector3 boxMin, Vector3 boxMax)
    {
        // A 1 unidad de profundidad, el borde derecho de la pantalla esta a tan(fovX/2)
        // del centro y el borde de arriba a tan(fovY/2). Multiplicamos los ejes de la
        // camara por esas cantidades para que el shader solo tenga que sumar.
        float tanY = Mathf.Tan(cam.fieldOfView * 0.5f * Mathf.Deg2Rad);
        float tanX = tanY * cam.aspect;
        Transform t = cam.transform;
        material.SetVector("_CamPos", t.position);
        material.SetVector("_CamRight", t.right * tanX);
        material.SetVector("_CamUp", t.up * tanY);
        material.SetVector("_CamForward", t.forward);

        material.SetVector("_BoxMin", boxMin);
        material.SetVector("_BoxMax", boxMax);

        material.SetFloat("_Density", density);
        material.SetFloat("_Steps", steps);
        material.SetVector("_Extinction", extinction);
        material.SetFloat("_Anisotropy", anisotropy);

        Graphics.Blit(source, rays, material, PassVolumetric);
        return true;
    }

    // Rayos 2D: lo brillante de la imagen se arrastra hacia el sol (pases 2 y 3 del shader).
    bool RenderRadial(RenderTexture source, RenderTexture rays, Vector3 toSun, Vector3 boxMin, Vector3 boxMax)
    {
        // Bajo el agua el sol se ve en la direccion contraria a la luz ya doblada:
        // mas cerca de la vertical que desde el aire.
        Vector3 apparentSun = toSun;
        if (refractSunUnderwater && IsInside(cam.transform.position, boxMin, boxMax) && toSun.y > 0f)
        {
            apparentSun = -Refract(-toSun, Vector3.up, 1f / IorWater);
        }

        // Que tan de frente miras al sol. Si esta detras de ti, no hay rayos.
        float lightDotView = Vector3.Dot(cam.transform.forward, apparentSun);
        if (lightDotView <= 0f) return false;

        // Donde cae el sol en la pantalla: un punto MUY lejos en su direccion, pasado
        // por las matrices view y projection (eso hace WorldToViewportPoint).
        // Resultado de 0 a 1, como i.uv; puede quedar fuera de la pantalla y esta bien.
        Vector3 sunViewport = cam.WorldToViewportPoint(cam.transform.position + apparentSun * 1000f);
        material.SetVector("_LightScreenPos", new Vector4(sunViewport.x, sunViewport.y, 0f, 0f));
        material.SetFloat("_LightDotView", lightDotView);

        material.SetFloat("_RadialSamples", radialSamples);
        material.SetFloat("_RadialDensity", radialDensity);
        material.SetFloat("_RadialWeight", radialWeight);
        material.SetFloat("_RadialDecay", radialDecay);
        material.SetFloat("_RadialExposure", radialExposure);
        material.SetFloat("_BrightThreshold", brightThreshold);

        RenderTexture bright = RenderTexture.GetTemporary(rays.width, rays.height, 0, RenderTextureFormat.ARGBHalf);
        bright.filterMode = FilterMode.Bilinear;
        bright.wrapMode = TextureWrapMode.Clamp; // las muestras fuera de pantalla repiten el borde

        Graphics.Blit(source, bright, material, PassBright);
        Graphics.Blit(bright, rays, material, PassRadial);

        RenderTexture.ReleaseTemporary(bright);
        return true;
    }

    // Volumen de agua: el plano de PlaneGen y waterDepth hacia abajo.
    void GetWaterBox(out Vector3 boxMin, out Vector3 boxMax)
    {
        PlaneGen plane = water.GetComponent<PlaneGen>();
        float half = (plane != null ? plane.size : 10f) * 0.5f;
        Vector3 c = water.transform.position;
        boxMin = new Vector3(c.x - half, c.y - water.waterDepth, c.z - half);
        boxMax = new Vector3(c.x + half, c.y, c.z + half);
    }

    static bool IsInside(Vector3 p, Vector3 min, Vector3 max)
    {
        return p.x > min.x && p.y > min.y && p.z > min.z
            && p.x < max.x && p.y < max.y && p.z < max.z;
    }

    // La misma refract() de HLSL (ley de Snell): i = direccion de entrada, n = normal, eta = n1/n2.
    static Vector3 Refract(Vector3 i, Vector3 n, float eta)
    {
        float cosI = -Vector3.Dot(n, i);
        float k = 1f - eta * eta * (1f - cosI * cosI);
        return k < 0f ? Vector3.zero : eta * i + (eta * cosI - Mathf.Sqrt(k)) * n;
    }
}
