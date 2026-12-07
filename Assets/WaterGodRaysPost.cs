using UnityEngine;

// Rayos de luz bajo el agua como postprocesado (Built-in).
// Ponlo en la CAMARA, asigna el shader Custom/WaterGodRaysPost y tu objeto de agua.
// No lo uses a la vez que el cubo de WaterGodRays: sumarias los rayos dos veces.
[RequireComponent(typeof(Camera))]
public class WaterGodRaysPost : MonoBehaviour
{
    public Shader shader;
    public WaterSimControl water;

    [Header("Rayos")]
    [ColorUsage(false, true)] public Color rayColor = new Color(1f, 0.97f, 0.85f);
    [Range(0f, 2f)] public float density = 0.3f;
    [Range(8, 64)] public int steps = 32;
    [Tooltip("Absorcion del agua por metro en R, G, B. El rojo se apaga primero.")]
    public Vector3 extinction = new Vector3(0.45f, 0.07f, 0.04f);
    [Range(0f, 0.95f)] public float anisotropy = 0.6f;
    [Tooltip("Calcula los rayos a media resolucion: ~4 veces mas barato y mas suave.")]
    public bool halfResolution = true;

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

    void OnRenderImage(RenderTexture source, RenderTexture destination)
    {
        Light sun = water != null && water.directionalLight != null ? water.directionalLight : RenderSettings.sun;
        if (shader == null || water == null || sun == null)
        {
            Graphics.Blit(source, destination);
            return;
        }
        if (material == null) material = new Material(shader);

        // --- Camara: lo necesario para deshacer la proyeccion en el shader ---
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

        // --- Volumen de agua: el plano de PlaneGen y waterDepth hacia abajo ---
        PlaneGen plane = water.GetComponent<PlaneGen>();
        float half = (plane != null ? plane.size : 10f) * 0.5f;
        Vector3 c = water.transform.position;
        material.SetVector("_BoxMin", new Vector3(c.x - half, c.y - water.waterDepth, c.z - half));
        material.SetVector("_BoxMax", new Vector3(c.x + half, c.y, c.z + half));

        // --- Sol ---
        // SetVector no convierte colores, asi que pasamos a lineal a mano si el proyecto es Linear.
        bool linear = QualitySettings.activeColorSpace == ColorSpace.Linear;
        Color sunColor = (linear ? sun.color.linear : sun.color) * sun.intensity;
        material.SetVector("_SunDir", -sun.transform.forward);
        material.SetVector("_SunColor", sunColor);

        // --- Ajustes ---
        material.SetColor("_RayColor", rayColor);
        material.SetFloat("_Density", density);
        material.SetFloat("_Steps", steps);
        material.SetVector("_Extinction", extinction);
        material.SetFloat("_Anisotropy", anisotropy);

        // Pase 0: rayos en una textura temporal. Pase 1: sumarlos sobre la imagen.
        int div = halfResolution ? 2 : 1;
        RenderTexture rays = RenderTexture.GetTemporary(
            Mathf.Max(1, source.width / div), Mathf.Max(1, source.height / div), 0, RenderTextureFormat.ARGBHalf);
        rays.filterMode = FilterMode.Bilinear;

        Graphics.Blit(source, rays, material, 0);
        material.SetTexture("_GodRayTex", rays);
        Graphics.Blit(source, destination, material, 1);

        RenderTexture.ReleaseTemporary(rays);
    }
}
