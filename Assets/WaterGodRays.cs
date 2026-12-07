using UnityEngine;

// Ponlo en un Cube (sin BoxCollider, y que NO sea hijo de otro objeto) con un
// material que use el shader Custom/WaterGodRays.
// Cada frame coloca y escala el cubo para que llene el agua:
// cara de arriba en la superficie, cara de abajo a waterDepth metros.
[RequireComponent(typeof(MeshRenderer))]
public class WaterGodRays : MonoBehaviour
{
    public WaterSimControl water;

    void OnEnable()
    {
        // En Built-in, _CameraDepthTexture solo existe si alguien la pide.
        // El shader la usa para que los rayos no atraviesen el suelo ni los objetos.
        if (Camera.main != null)
        {
            Camera.main.depthTextureMode |= DepthTextureMode.Depth;
        }
    }

    void LateUpdate()
    {
        if (water == null)
        {
            return;
        }

        PlaneGen plane = water.GetComponent<PlaneGen>();
        float size = plane != null ? plane.size : 10f;
        float depth = Mathf.Max(water.waterDepth, 0.01f);

        transform.rotation = Quaternion.identity;
        transform.position = water.transform.position + Vector3.down * (depth * 0.5f);
        transform.localScale = new Vector3(size, depth, size);
    }
}
