/// Declarations matching shim.h. Keep in sync with that header.
module hackerscad.kernel.occt.c;

extern (C) nothrow @nogc:

struct hc_shape;

struct hc_mesh
{
    int nverts;
    float* verts;
    int ntris;
    int* tris;
    int nfaces;
    int* face_start;
}

enum HC_FUSE = 0, HC_CUT = 1, HC_COMMON = 2;
enum HC_EDGE_LINE = 0, HC_EDGE_CIRCLE = 1, HC_EDGE_OTHER = 2;

const(char)* hc_last_error();
const(char)* hc_occt_version();

enum HC_WORKAROUND_MESH_DIVIDE = 0, HC_WORKAROUND_SHELL_STRATEGIES = 1, HC_WORKAROUND_HELIX_PIECES = 2,
    HC_WORKAROUND_MESH_VOLUME = 3,
    HC_WORKAROUND_OFFSET_TOLERANCE = 4,
    HC_WORKAROUND_FILL_CHORDS = 5,
    HC_WORKAROUND_MESH_HOLES = 6;
void hc_workaround(int which, int on);
void hc_set_threads(int n);

int hc_history_size();
void hc_history_get(int* input, int* index);
int hc_history_also_size();
int hc_history_edges_size();
void hc_history_edges_get(int* face, int* input, int* index);
void hc_history_also_get(int* face, int* input, int* index);

void hc_shape_free(hc_shape* s);

hc_shape* hc_box(double dx, double dy, double dz);
hc_shape* hc_cylinder(double r, double h);
hc_shape* hc_cone(double r1, double r2, double h);
hc_shape* hc_sphere(double r);
hc_shape* hc_torus(double major, double minor);

hc_shape* hc_rect(double w, double h);
hc_shape* hc_circle(double r);
hc_shape* hc_ellipse(double rx, double ry);
hc_shape* hc_polygon(const(double)* xy, int n);
hc_shape* hc_spline_profile(const(double)* xy, int n);
hc_shape* hc_text(const(char)* utf8, double size, const(char)* font, int aspect, double spacing, double lineSpacing);
hc_shape* hc_profile_round(const(hc_shape)* s, double r);
hc_shape* hc_profile_offset(const(hc_shape)* s, double d);
hc_shape* hc_extrude(const(hc_shape)* s, double height, double taper_rad);
hc_shape* hc_revolve(const(hc_shape)* s, double ox, double oy, double oz, double dx, double dy, double dz, double angle_rad);

hc_shape* hc_translate(const(hc_shape)* s, double x, double y, double z);
hc_shape* hc_rotate(const(hc_shape)* s, double ax, double ay, double az, double angle_rad);
hc_shape* hc_scale(const(hc_shape)* s, double factor);
hc_shape* hc_scale_xyz(const(hc_shape)* s, double sx, double sy, double sz);
hc_shape* hc_mirror(const(hc_shape)* s, double nx, double ny, double nz);

hc_shape* hc_boolean(const(hc_shape)* a, const(hc_shape)* b, int op);
hc_shape* hc_boolean_merged(const(hc_shape)* a, const(hc_shape)* b, int op);
hc_shape* hc_fuse_all(const(hc_shape*)* shapes, int n);
hc_shape* hc_cut_all(const(hc_shape)* a, const(hc_shape*)* tools, int n);
hc_shape* hc_tiles(const(hc_shape*)* motifs, int nm, const(double)* place, int n, const(hc_shape)* region, int mode, double minArea);
hc_shape* hc_wrap_tool(const(hc_shape)* s, int face, const(hc_shape)* profile, int project, const(double)* at, const(double)* dir, double inner, double outer);
hc_shape* hc_wrap_direct(const(hc_shape)* s, int face, const(hc_shape)* profile, int project, const(double)* at, const(double)* dir, double floor);
int hc_spots(const(hc_shape)* s, int n, double margin, double* buf);
int hc_wrap_skipped();
hc_shape* hc_wrap_flat(const(hc_shape)* s, int face, const(double)* at, double* round_, double* middle);
int hc_wrap_outside(const(hc_shape)* s, int face, const(hc_shape)* profile, int project, const(double)* at, const(double)* dir, double floor, int* out_, int max, int* regions);
hc_shape* hc_profile_regions(const(hc_shape)* profile, const(int)* which, int n);
hc_shape* hc_offset_solid(const(hc_shape)* s, double d, int sharp);
int hc_touching_count(const(hc_shape)* s);
hc_shape* hc_bridge_touching(const(hc_shape)* s, double r);
int hc_mass_props(const(hc_shape)* s, ref double[7] output);
hc_shape* hc_section(const(hc_shape)* s, ref const double[3] origin, ref const double[3] normal);
int hc_solid_count(const(hc_shape)* s);
hc_shape* hc_solid(const(hc_shape)* s, int index);

int hc_edge_count(const(hc_shape)* s);
int hc_face_count(const(hc_shape)* s);
int hc_edge_info(const(hc_shape)* s, int index, ref double[23] output);
int hc_face_outer_edges(const(hc_shape)* s, int face, int* output, int max);
int hc_profile_part_count(const(hc_shape)* s, int which);
hc_shape* hc_profile_part(const(hc_shape)* s, int which, int index);
int hc_face_info(const(hc_shape)* s, int index, ref double[8] output);

int hc_edge_faces(const(hc_shape)* s, int* output);

hc_shape* hc_fillet(const(hc_shape)* s, const(int)* edges, int nedges, double r);
hc_shape* hc_fillet_var(const(hc_shape)* s, const(int)* edges, int nedges, double r1, double r2);
hc_shape* hc_chamfer(const(hc_shape)* s, const(int)* edges, int nedges, double d);
hc_shape* hc_spline_ends(const(double)* xyz, int n, ref const(double)[3] t0, ref const(double)[3] t1, double weight);
hc_shape* hc_loft_along(const(hc_shape*)* profiles, int n, const(hc_shape)* path);
hc_shape* hc_remove_faces(const(hc_shape)* s, const(int)* faces, int nfaces);
hc_shape* hc_faces_open(const(hc_shape)* s, const(int)* faces, int nfaces);
hc_shape* hc_offset_faces(const(hc_shape)* s, const(int)* faces, int nfaces, double d);
hc_shape* hc_shell_walls(const(hc_shape)* s, const(int)* faces, int nfaces, double thickness, const(int)* walls,
    const(double)* values, int nwalls, int outward);
hc_shape* hc_chamfer_on(const(hc_shape)* s, const(int)* edges, const(int)* faces, int nedges, double d, double d2,
    double angle);
int hc_point_inside(const(hc_shape)* s, double x, double y, double z);
int hc_face_cylinder(const(hc_shape)* s, int index, ref double[11] out_);
int hc_face_axis(const(hc_shape)* s, int index, ref double[6] out_);
hc_shape* hc_sweep_solid(const(hc_shape)* s, double vx, double vy, double vz);
hc_shape* hc_face_prism(const(hc_shape)* s, int face, double vx, double vy, double vz);
hc_shape* hc_shell(const(hc_shape)* s, const(int)* faces, int nfaces, double thickness);
hc_shape* hc_draft(const(hc_shape)* s, const(int)* faces, int nfaces, double angle_rad,
    double px, double py, double pz, double nx, double ny, double nz);

double hc_volume(const(hc_shape)* s);
double hc_area(const(hc_shape)* s);
int hc_bbox(const(hc_shape)* s, ref double[6] output);
int hc_is_valid(const(hc_shape)* s);
double hc_distance(const(hc_shape)* a, const(hc_shape)* b, ref double[6] output);

hc_mesh* hc_tessellate(const(hc_shape)* s, double linear_deflection, double angular_deflection);
void hc_mesh_free(hc_mesh* m);

hc_shape* hc_from_mesh(const(float)* verts, int nverts, const(int)* tris, int ntris, double tolerance);
hc_shape* hc_polyline(const(double)* xyz, int n, int closed);
hc_shape* hc_spline(const(double)* xyz, int n, int closed);
hc_shape* hc_spline_poles(const(double)* xyz, int n);
int hc_font_known(const(char)* font, int style);
const(char)* hc_font_family(const(char)* font);
const(char)* hc_font_families();
hc_shape* hc_outline_path(const(double)* data, int n);
hc_shape* hc_wire3(const(double)* data, int n);
hc_shape* hc_edges_path(const(hc_shape)* s, const(int)* idx, int n);
hc_shape* hc_projected_curve(const(hc_shape)* a, const(hc_shape)* b, ref const double[3] na, ref const double[3] nb);
hc_shape* hc_helix(double r, double pitch, double height, int left);
hc_shape* hc_helix_tapered(double r, double pitch, double height, int left, double taper);
hc_shape* hc_iso_thread(double d, double pitch, double length, double chamfer);
hc_shape* hc_thread_band(const(double)* rz, int n, double lead, double length, double slope);
int hc_path_frame(const(hc_shape)* path, int at_end, ref double[6] out_);
int hc_path_sample(const(hc_shape)* path, int n, double* out_);
hc_shape* hc_grid_solid(const(double)* xyz, int rings, int per);
hc_shape* hc_grid_hollow(const(double)* outer, int outerRings, const(double)* inner, int innerRings, int per);
hc_shape* hc_outline(const(double)* data, int n);
hc_shape* hc_extrude_shear(const(hc_shape)* s, double height, double dx, double dy);
hc_shape* hc_outline_regions(const(double)* data, int n, int* fullCount);
hc_shape* hc_sweep(const(hc_shape)* profile, const(hc_shape)* path, int frenet);
hc_shape* hc_sweep_ex(const(hc_shape)* profile, const(hc_shape)* path, int frenet, const(double)* angles, int n,
    ref const double[3] up, const(hc_shape)* guide);
hc_shape* hc_sweep_twisted(const(hc_shape)* profile, const(hc_shape)* path, int frenet, double twist);
hc_shape* hc_loft(const(hc_shape*)* profiles, int n, int ruled);
hc_shape* hc_loft_open(const(hc_shape*)* paths, int n, int ruled);
hc_shape* hc_join_touching(const(hc_shape)* a, const(hc_shape)* b, int glue);
hc_shape* hc_thread_direct(const(double)* rz, int n, double lead, double length, double chamfer, double rOut);
hc_shape* hc_thread_sleeve(const(double)* rz, int n, double lead, double length, int sides, double rPoly);
hc_shape* hc_join_coincident(const(hc_shape)* a, const(hc_shape)* b);
hc_shape* hc_fill(const(hc_shape)* path, const(hc_shape)* s, const(int)* idx, int n, const(int)* tangent, int nt,
    const(double)* xyz, int np);
hc_shape* hc_thicken_loft(const(hc_shape*)* paths, int n, int ruled, double t);
hc_shape* hc_split_by(const(hc_shape)* s, const(hc_shape)* tool);
hc_shape* hc_thicken(const(hc_shape)* s, double t);
int hc_normal_at(const(hc_shape)* s, ref const double[3] p, ref double[6] output);
hc_shape* hc_face_thick(const(hc_shape)* s, int face, double depth);
hc_shape* hc_molding(const(hc_shape)* spine, const(hc_shape)* profile, int out_);
hc_shape* hc_split_face(const(hc_shape)* s, int face, const(hc_shape)* tool, const(double)* plane, int mode);
int hc_split_face_inside(int* dst, int max);
hc_shape* hc_enclosed(const(hc_shape*)* parts, int n, const(double)* planes, int np);
hc_shape* hc_sew(const(hc_shape*)* parts, int n, double tolerance, int* free_edges);
int hc_hlr(const(hc_shape)* s, double dx, double dy, double dz, double ux, double uy, double uz, double deflection,
    double** out_);
int hc_face_loops(const(hc_shape)* s, int face, double deflection, double** out_);
void hc_free(void* p);
int hc_write_step(const(hc_shape*)* shapes, const(char*)* names, int n, const(char)* path,
    const(char*)* faceNames, const(char)* system, const(char)* note);
int hc_face_names_size();
const(char)* hc_face_name(int i);
hc_shape* hc_read_step(const(char)* path);
