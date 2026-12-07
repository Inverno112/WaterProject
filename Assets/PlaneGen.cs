using UnityEngine;

[RequireComponent(typeof(MeshFilter), typeof(MeshRenderer))]
public class PlaneGen : MonoBehaviour
{
    [SerializeField] private int resolution = 128;
    public float size = 10f;
    public Material WaterMaterial;


    // Start is called once before the first execution of Update after the MonoBehaviour is created
    void Awake()
    {
        GeneratePlane();
    }

    public void SetResolution(int newResolution)
    {
        newResolution = Mathf.Clamp(newResolution, 16, 512);
        if (resolution != newResolution)
        {
            resolution = newResolution;
            GeneratePlane();
        }
    }

    void GeneratePlane()
    {
        Mesh mesh = new Mesh();
        int vertCount = (resolution + 1) * (resolution + 1);
        Vector3[] vertices = new Vector3[vertCount];
        Vector2[] uvs = new Vector2[vertCount];
        int[] triangles = new int[resolution * resolution * 6];
        
        // Generate vertices and UVs (0, 0) to (1, 1)
        for (int i = 0, z = 0; z <= resolution; z++)
        {
            for (int x = 0; x <= resolution; x++, i++)
            {
                float xPos = ((float)x / resolution - 0.5f) * size;
                float zPos = ((float)z / resolution - 0.5f) * size;
                vertices[i] = new Vector3(xPos, 0, zPos);
                uvs[i] = new Vector2((float)x / resolution, (float)z / resolution);
            }
        }

        // Generate triangles (ti = triangle index, vi = vertex index)
        for (int ti = 0, vi = 0, z = 0; z < resolution; z++, vi++)
        {
            for (int x = 0; x < resolution; x++, ti += 6, vi++)
            {
                //this cycle creates two triangles for each square in the grid
                triangles[ti] = vi;
                triangles[ti + 1] = vi + resolution + 1;
                triangles[ti + 2] = vi + 1;
                triangles[ti + 3] = vi + 1;
                triangles[ti + 4] = vi + resolution + 1;
                triangles[ti + 5] = vi + resolution + 2;
            }
        }
        mesh.vertices = vertices;
        mesh.uv = uvs;
        mesh.triangles = triangles;
        mesh.RecalculateNormals();
        GetComponent<MeshFilter>().mesh = mesh;
        MeshRenderer meshRenderer = GetComponent<MeshRenderer>();
        meshRenderer.material = WaterMaterial;
    }

 }
