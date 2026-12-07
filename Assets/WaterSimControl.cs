using UnityEngine;
using UnityEngine.InputSystem;

public class WaterSimControl : MonoBehaviour
{
    [Header("Cáusticas")]
    [SerializeField]private Material ObjectCaustic;
    public Shader causticsShader;
    public float waterDepth = 2.0f;
    [Range(0f, 2f)] public float causticsIntensity = 0.5f;
    public Light directionalLight;

    [SerializeField]private Material causticsMaterial;
    [SerializeField]private RenderTexture causticsRT;

    [Header("Configuración de la simulación")]
    public Shader simShader;
    public int simResolution = 128;
    public float dropRadius = 0.05f;
    public float dropStrength = 0.05f;

    private Material simMaterial;
    private bool createdCausticsMaterial;
    [SerializeField]private RenderTexture rTA;

    private RenderTexture rTB;

    [Header("Input System")]
    [SerializeField] private InputActionAsset inputActions;
    private InputAction fightAction;

    private Renderer waterRenderer;
    private PlaneGen planeGen;

    void Start()
    {
        if(directionalLight==null)directionalLight = RenderSettings.sun;
        waterRenderer = GetComponent<Renderer>();
        planeGen = GetComponent<PlaneGen>();
        simResolution = Mathf.Clamp(simResolution, 16, 512);

        if (planeGen != null)
        {
            planeGen.SetResolution(simResolution);
        }

        if (simShader != null)
        {
            simMaterial = new Material(simShader);
        }
        else
        {
            Debug.LogError("WaterSimControl: simShader no esta asignado.");
        }

        // Configurar Input System de forma segura
        if (inputActions != null)
        {
            inputActions.Enable();
            // Busca "Fight", "Attack" o "Fire" por si el mapa usa el nombre por defecto de Unity
            fightAction = inputActions.FindAction("Fight") ?? inputActions.FindAction("Attack") ?? inputActions.FindAction("Fire");
        }

        if (fightAction == null)
        {
            Debug.LogWarning("No se encontró la acción 'Fight' en el InputActionAsset. Se usará clic izquierdo directo como respaldo.");
        }

        // Crear RenderTextures
        rTA = CreateRenderTexture();
        rTB = CreateRenderTexture();

        // Asignar siempre la malla generada al collider
        MeshCollider meshCollider = GetComponent<MeshCollider>();
        if (meshCollider == null)
        {
            meshCollider = gameObject.AddComponent<MeshCollider>();
        }
        MeshFilter meshFilter = GetComponent<MeshFilter>();
        if (meshFilter != null)
        {
            meshCollider.sharedMesh = meshFilter.sharedMesh;
        }

        // Inicializar Cáusticas
        if (causticsShader != null)
        {
            if (causticsMaterial == null)
            {
                causticsMaterial = new Material(causticsShader);
                createdCausticsMaterial = true;
            }

            RenderTextureFormat causticsFormat = SystemInfo.SupportsRenderTextureFormat(RenderTextureFormat.RFloat)
                ? RenderTextureFormat.RFloat
                : RenderTextureFormat.ARGBFloat;
            causticsRT = new RenderTexture(simResolution, simResolution, 0, causticsFormat);
            causticsRT.filterMode = FilterMode.Bilinear;
            causticsRT.wrapMode = TextureWrapMode.Clamp;
            if (!causticsRT.Create())
            {
                Debug.LogError("WaterSimControl: no se pudo crear la RenderTexture de cáusticas.");
            }
        }
    }

    RenderTexture CreateRenderTexture()
    {
        RenderTexture rt = new RenderTexture(simResolution, simResolution, 0, RenderTextureFormat.ARGBFloat);
        rt.filterMode = FilterMode.Bilinear;
        rt.wrapMode = TextureWrapMode.Clamp;
        rt.Create();

        // Limpiar textura a cero al iniciar
        RenderTexture active = RenderTexture.active;
        RenderTexture.active = rt;
        GL.Clear(false, true, Color.clear);
        RenderTexture.active = active;

        return rt;
    }

    void Update()
    {
        // Comprueba la acción del InputActionAsset o el clic izquierdo del ratón como respaldo
        bool clicked = (fightAction != null && fightAction.IsPressed()) || 
                       (Mouse.current != null && Mouse.current.leftButton.isPressed);

        if (clicked && Camera.main != null && Mouse.current != null)
        {
            Ray ray = Camera.main.ScreenPointToRay(Mouse.current.position.ReadValue());
            if (Physics.Raycast(ray, out RaycastHit hit))
            {
                if (hit.collider.gameObject == gameObject)
                {
                    AddDrop(hit.textureCoord, dropRadius, dropStrength);
                    Debug.Log($"Drop added at UV: {hit.textureCoord}, Radius: {dropRadius}, Strength: {dropStrength}");
                }
            }
        }
    }

    void FixedUpdate()
    {
        if (simMaterial == null)
        {
            return;
        }

        StepSimulation();
        StepSimulation();
        UpdateNormals();

         if (waterRenderer != null && waterRenderer.material != null)
        {
            waterRenderer.material.SetTexture("_WaterTex", rTA);
        }
        else
        {
            Debug.LogWarning("Water Renderer o su material no están asignados correctamente.");
        
        }

        if (causticsMaterial != null && causticsRT != null && causticsRT.IsCreated())
        {

            float planeSize = planeGen != null ? planeGen.size : 10f;
            Vector3 lightDir = directionalLight != null ? -directionalLight.transform.forward : Vector3.up;

            causticsMaterial.SetVector("_LightDir", new Vector4(lightDir.x, lightDir.y, lightDir.z, 0));
            causticsMaterial.SetFloat("_PlaneSize", planeSize);
            causticsMaterial.SetFloat("_WaterDepth", waterDepth);
            causticsMaterial.SetFloat("_CausticsIntensity", causticsIntensity);
            causticsMaterial.SetTexture("_MainTex", rTA);
            Graphics.Blit(rTA, causticsRT, causticsMaterial);
            Shader.SetGlobalTexture("_CausticsTex", causticsRT);
            Shader.SetGlobalVector("_WaterBounds", new Vector4(
                transform.position.x,
                transform.position.z,
                planeSize,
                transform.position.y
            ));
        }

       
    }

    void AddDrop(Vector2 uv, float radius, float strength)
    {
        if (simMaterial == null)
        {
            return;
        }

        // Asegúrate de que estos nombres coincidan con los de tu WaterSim.shader
        simMaterial.SetVector("_Center", new Vector4(uv.x, uv.y, 0, 0));
        simMaterial.SetFloat("_Radius", radius);
        simMaterial.SetFloat("_Strength", strength);

        Graphics.Blit(rTA, rTB, simMaterial, 0);
        SwapRenderTextures();
    }

    void StepSimulation()
    {
        if (simMaterial == null)
        {
            return;
        }

        //Graphics.Blit()=> Renderiza la textura de entrada (rTA) 
        // en la textura de salida (rTB) usando el material simMaterial 
        // y el pase 1 del shader.
        Graphics.Blit(rTA, rTB, simMaterial, 1);
        SwapRenderTextures();
    }

    void UpdateNormals()
    {
        if (simMaterial == null)
        {
            return;
        }

        // CORRECCIÓN 2: Pase 2 para las normales (tenías puesto el 1)
        Graphics.Blit(rTA, rTB, simMaterial, 2);
        SwapRenderTextures();
    }

    void SwapRenderTextures()
    {
        RenderTexture temp = rTA;
        rTA = rTB;
        rTB = temp;
    }

    void OnDestroy()
    {
        if (rTA != null) rTA.Release();
        if (rTB != null) rTB.Release();
        if (causticsRT != null) causticsRT.Release();
        if (simMaterial != null) Destroy(simMaterial);
        if (createdCausticsMaterial && causticsMaterial != null) Destroy(causticsMaterial);
    }
}
