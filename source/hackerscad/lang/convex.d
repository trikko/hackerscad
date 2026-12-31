/// hull() and minkowski(): convex hulls and Minkowski sums of solids and
/// profiles, computed on their surfaces' points (geom/hull) and turned back
/// into solids by the kernel.
module hackerscad.lang.convex;

import std.algorithm : max, min;
import std.format : format;
import std.math : abs, acos, PI;

import hackerscad.geom.hull;
import hackerscad.geom.mesh;
import hackerscad.geom.vec;
import hackerscad.kernel.brep;
import hackerscad.io.outlines : Round;
import hackerscad.lang.errors;

/// How closely curved surfaces are followed: a hull of a sphere is
/// made of flat facets this close to it (mm, and at most this angle
/// between facets). Finer would multiply the points, and a Minkowski sum
/// multiplies the points of its two shapes.
enum deflection = 0.05, angularDeflection = 0.2;

/// The most pieces a Minkowski sum of a shape that is not convex is made
/// of (one per convex flat face or curved triangle): beyond it the sum
/// would take minutes and gigabytes.
enum maxPieces = 500;

/// The points of a solid's or profile's surface.
Vec3[] pointsOf(BrepKernel k, Brep b)
{
    auto m = k.tessellate(b, deflection, angularDeflection).welded;
    auto r = new Vec3[m.vertexCount];
    foreach (i; 0 .. m.vertexCount)
        r[i] = m.vertex(i);
    return r;
}

/// A plane through points (origin and unit normal), when they all lie on one.
bool commonPlane(const Vec3[] pts, out Vec3 origin, out Vec3 normal)
{
    if (pts.length < 3)
        return false;
    Vec3 lo = pts[0], hi = pts[0];
    foreach (p; pts)
    {
        lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z));
        hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z));
    }
    immutable eps = 1e-6 * max(1.0, (hi - lo).length);
    // the normal of the largest triangle from the first point
    origin = pts[0];
    size_t far;
    foreach (i, p; pts)
        if ((p - origin).length > (pts[far] - origin).length)
            far = i;
    Vec3 best;
    foreach (p; pts)
    {
        auto n = (pts[far] - origin).cross(p - origin);
        if (n.length > best.length)
            best = n;
    }
    if (best.length <= eps * eps)
        return false;
    // one way for every plane: up, or else towards +Y, or else +X (two
    // profiles of one plane get the same normal, and their faces join)
    normal = best.normalized;
    if (normal.z < -1e-9 || (abs(normal.z) <= 1e-9 && (normal.y < -1e-9 || (abs(normal.y) <= 1e-9 && normal.x < 0))))
        normal = -normal;
    foreach (p; pts)
        if (abs((p - origin).dot(normal)) > eps)
            return false;
    return true;
}

/// The turn that takes Z to `normal` (axis and angle): a profile drawn on XY
/// turned so and moved to a point lies in the plane.
void turnFromZ(Vec3 normal, out Vec3 axis, out double angle)
{
    auto z = Vec3(0, 0, 1);
    auto c = z.cross(normal);
    angle = acos(max(-1.0, min(1.0, z.dot(normal))));
    if (c.length < 1e-12)
        axis = Vec3(1, 0, 0);   // along Z already, or opposite: half a turn about X
    else
        axis = c.normalized;
}

/// v turned by `angle` about the unit `axis` (Rodrigues).
Vec3 turned(Vec3 v, Vec3 axis, double angle)
{
    import std.math : cos, sin;
    return v * cos(angle) + axis.cross(v) * sin(angle) + axis * (axis.dot(v) * (1 - cos(angle)));
}

/// Points of a plane as x, y along the plane's own axes (Z turned onto
/// the normal takes X and Y to them).
double[2][] flatten(const Vec3[] pts, Vec3 origin, Vec3 normal)
{
    Vec3 axis;
    double angle;
    turnFromZ(normal, axis, angle);
    immutable u = turned(Vec3(1, 0, 0), axis, angle), v = turned(Vec3(0, 1, 0), axis, angle);
    auto r = new double[2][pts.length];
    foreach (i, p; pts)
        r[i] = [(p - origin).dot(u), (p - origin).dot(v)];
    return r;
}

/// A profile from a polygon drawn in the plane's own axes.
Brep placedPolygon(BrepKernel k, const(double[2])[] corners, Vec3 origin, Vec3 normal)
{
    double[] xy;
    foreach (c; corners)
        xy ~= [c[0], c[1]];
    Vec3 axis;
    double angle;
    turnFromZ(normal, axis, angle);
    auto b = k.polygon(xy);
    if (angle > 1e-12)
        b = k.rotate(b, axis, angle);
    return k.translate(b, origin);
}

/// The solid of a hull mesh.
Brep solidOf(BrepKernel k, Vec3[] pts, Span span)
{
    try
        return k.fromMesh(convexHull(pts));
    catch (HullException e)
        throw new HcadError(Code.type, e.msg, span);
}

/// The convex hull of solids and profiles: a solid, or a profile when
/// they are all profiles in one plane.
Brep hullOf(BrepKernel k, Brep[] items, bool allFlat, Span span, out bool flat)
{
    Vec3[] pts;
    foreach (b; items)
        pts ~= pointsOf(k, b);
    Vec3 origin, normal;
    flat = allFlat && commonPlane(pts, origin, normal);
    if (!flat)
        return solidOf(k, pts, span);
    auto corners = convexHull2(flatten(pts, origin, normal));
    if (corners.length < 3)
        throw new HcadError(Code.type, "the profiles are on a line: their hull has no area", span);
    // as lines and arcs, tangent where they meet: the hull of a curve not a polygon of dozens of sides,
    // each a face of what is extruded from it and of every boolean after (a case round Carlo: 69 sides,
    // 138 once offset, booleans of hundreds of faces)
    auto segs = tangentHull(corners, deflection);
    if (segs.length)
        try
        {
            auto b = k.outline(segs);
            Vec3 axis;
            double angle;
            turnFromZ(normal, axis, angle);
            if (angle > 1e-12)
                b = k.rotate(b, axis, angle);
            return k.translate(b, origin);
        }
        catch (KernelException)
        {
        }
    return placedPolygon(k, corners, origin, normal);
}

/// A convex polygon (counter-clockwise) as lines and arcs: its runs of
/// corners on a circle read as arcs (as a section's outline is read), the
/// rest corners; then each two neighbours joined by the line touching both
/// from outside, each circle's arc between where those lines touch it. So
/// lines and arcs meet tangent, exactly: an offset of the outline puts no
/// sliver of an arc where they meet. Empty when the result does not hold
/// every corner within `tol` outside it (then the polygon stands).
OutlineSeg[] tangentHull(const(double[2])[] corners, double tol)
{
    import std.math : atan2, cos, sin, sqrt;
    import hackerscad.geom.outlinefit : fit, P2, withoutSlivers;
    struct Site
    {
        P2 c;
        double r = 0; /// 0: a corner
    }
    P2[] pts;
    foreach (c; corners)
        pts ~= [c[0], c[1]];
    auto els = withoutSlivers(fit(pts, tol, false, 3 * tol));
    if (els.length == 0)
        return null;
    if (els.length == 1 && els[0].circle)
        return [OutlineSeg(OutlineSeg.Kind.ellipse, els[0].center[0], els[0].center[1], els[0].radius,
            els[0].radius, 0), OutlineSeg(OutlineSeg.Kind.end)];
    Site[] sites;
    foreach (i, e; els)
    {
        immutable prevArc = els[(i + els.length - 1) % els.length].arc;
        if (e.circle)
            return null;
        if (e.arc)
        {
            // an arc of a convex outline turns left; one bent the other way is no part of a hull
            if (e.sweep <= 0)
                return null;
            if (sites.length && sites[$ - 1].r > 0 && dist2(sites[$ - 1].c, e.center) < tol * tol
                && abs(sites[$ - 1].r - e.radius) < tol)
                continue;
            sites ~= Site(e.center, e.radius);
        }
        else if (!prevArc)
            sites ~= Site(e.from, 0);
    }
    if (sites.length > 1 && sites[0].r > 0 && sites[$ - 1].r > 0 && dist2(sites[0].c, sites[$ - 1].c) < tol * tol
        && abs(sites[0].r - sites[$ - 1].r) < tol)
        sites = sites[0 .. $ - 1];
    if (sites.length < 2)
        return null;
    // the line touching a and b from outside, both on its left going from a to b: where it touches each
    immutable n = sites.length;
    auto from = new P2[n], to = new P2[n];
    foreach (i; 0 .. n)
    {
        auto a = sites[i], b = sites[(i + 1) % n];
        immutable dx = b.c[0] - a.c[0], dy = b.c[1] - a.c[1], l = sqrt(dx * dx + dy * dy);
        if (l <= abs(a.r - b.r) + 1e-9)
            return null;
        immutable ux = dx / l, uy = dy / l, c = (a.r - b.r) / l, sn = sqrt(1 - c * c);
        // the outward normal: along the way by c, to its right by sn
        immutable nx = c * ux + sn * uy, ny = c * uy - sn * ux;
        from[i] = [a.c[0] + a.r * nx, a.c[1] + a.r * ny];
        to[i] = [b.c[0] + b.r * nx, b.c[1] + b.r * ny];
    }
    OutlineSeg[] segs;
    foreach (i; 0 .. n)
    {
        // into site i along the line from the one before, round it, out along the next
        auto s = sites[i];
        immutable P2 inAt = to[(i + n - 1) % n], outAt = from[i];
        if (s.r > 0)
        {
            immutable a0 = atan2(inAt[1] - s.c[1], inAt[0] - s.c[0]);
            double a1 = atan2(outAt[1] - s.c[1], outAt[0] - s.c[0]);
            while (a1 <= a0)
                a1 += 2 * PI;
            immutable sweep = a1 - a0;
            if (sweep >= 2 * PI - 1e-9)
                return null;
            if (sweep * s.r > 1e-6)
            {
                immutable m = (a0 + a1) / 2;
                segs ~= OutlineSeg(OutlineSeg.Kind.arc, inAt[0], inAt[1], outAt[0], outAt[1],
                    s.c[0] + s.r * cos(m), s.c[1] + s.r * sin(m));
            }
        }
        segs ~= OutlineSeg(OutlineSeg.Kind.line, from[i][0], from[i][1], to[i][0], to[i][1]);
    }
    segs ~= OutlineSeg(OutlineSeg.Kind.end);
    // every corner of the polygon inside it, or outside by the tolerance at most: on the left of each line
    // (as far as it reaches) or within the radius of a circle round which the outline turns
    foreach (q; corners)
    {
        double outside = -double.infinity;
        bool beside;
        foreach (i; 0 .. n)
        {
            immutable dx = to[i][0] - from[i][0], dy = to[i][1] - from[i][1], l = sqrt(dx * dx + dy * dy);
            if (l < 1e-12)
                continue;
            // the signed distance out of the line (right of it)
            outside = max(outside, ((q[0] - from[i][0]) * dy - (q[1] - from[i][1]) * dx) / l);
        }
        // a corner beyond a line's reach, round an arc: its distance from the circle
        foreach (st; sites)
            if (st.r > 0)
                beside = beside || sqrt(dist2(q, st.c)) <= st.r + tol;
        if (outside > tol && !beside)
            return null;
    }
    return segs;
}

private double dist2(const double[2] a, const double[2] b) => (a[0] - b[0]) ^^ 2 + (a[1] - b[1]) ^^ 2;

/// The convex hull of `pts` grown by `r` (> 0) all round, its edges and
/// corners rounded: the hull of its corners each moved out in 42 directions
/// spread over a sphere (a Minkowski sum with a ball of 42 corners, made a
/// little bigger so that it is never nearer than `r`, 2% farther at most).
/// No offset of a polyhedron of thousands of faces (which the kernel often
/// cannot do), and no sharp corners shooting out where faces of the hull meet
/// almost flat.
Brep grownHullOf(BrepKernel k, Vec3[] pts, double r, Span span)
{
    import std.math : cos, sqrt;
    Mesh m;
    try
        m = convexHull(pts);
    catch (HullException e)
        throw new HcadError(Code.type, e.msg, span);
    // the directions: an icosahedron's 12 corners and its 30 edges' middles, on the sphere; between
    // neighbours at most about 24° apart, so a point is within 12° of one: scaled by 1 / cos 12°
    immutable t = (1 + sqrt(5.0)) / 2;
    Vec3[] ico = [Vec3(-1, t, 0), Vec3(1, t, 0), Vec3(-1, -t, 0), Vec3(1, -t, 0), Vec3(0, -1, t), Vec3(0, 1, t),
        Vec3(0, -1, -t), Vec3(0, 1, -t), Vec3(t, 0, -1), Vec3(t, 0, 1), Vec3(-t, 0, -1), Vec3(-t, 0, 1)];
    Vec3[] dirs;
    foreach (v; ico)
        dirs ~= v.normalized;
    immutable edge = (ico[0] - ico[1]).length;
    foreach (i; 0 .. ico.length)
        foreach (j; i + 1 .. ico.length)
            if (abs((ico[i] - ico[j]).length - edge) < 1e-9)
                dirs ~= (ico[i] + ico[j]).normalized;
    immutable reach = r / cos(12.5 * PI / 180);
    Vec3[] grown;
    grown.reserve(m.vertexCount * dirs.length);
    foreach (i; 0 .. m.vertexCount)
        foreach (d; dirs)
            grown ~= m.vertex(i) + d * reach;
    return solidOf(k, grown, span);
}

/// Area of a polygon (positive counter-clockwise).
double area2(const(double[2])[] p)
{
    double a = 0;
    foreach (i; 0 .. p.length)
    {
        auto q = p[i], r = p[(i + 1) % p.length];
        a += q[0] * r[1] - r[0] * q[1];
    }
    return a / 2;
}

/// The Minkowski sum of two solids, or of two profiles in one plane: every
/// point of the one moved by every point of the other. One of them must
/// be convex (a sphere, a cylinder, a box…); the other may be anything.
Brep minkowskiOf(BrepKernel k, Brep a, Brep b, bool flat, Span span)
{
    auto ma = k.tessellate(a, deflection, angularDeflection).welded;
    auto mb = k.tessellate(b, deflection, angularDeflection).welded;
    Vec3[] pa, pb;
    foreach (i; 0 .. ma.vertexCount)
        pa ~= ma.vertex(i);
    foreach (i; 0 .. mb.vertexCount)
        pb ~= mb.vertex(i);
    // with a ball (a disc for profiles), the sum is an offset: exact, and
    // fast whatever the other shape
    // (when the kernel's offset fails on a shape, the general way below)
    Vec3 centre;
    double r;
    try
    {
        if (isBall(pb, k.bbox(b), flat ? k.area(b) : k.volume(b), flat, centre, r))
            return flat ? k.profileOffset(k.translate(a, centre), r) : k.offset(k.translate(a, centre), r);
        if (isBall(pa, k.bbox(a), flat ? k.area(a) : k.volume(a), flat, centre, r))
            return flat ? k.profileOffset(k.translate(b, centre), r) : k.offset(k.translate(b, centre), r);
    }
    catch (KernelException)
    {
    }
    // with a box along the axes (and the other made of flat and cylindrical faces): the other swept along
    // its three sides in turn, exact and quick; the piece by piece way below joins hundreds of hulls
    if (!flat)
        foreach (pair; [[a, b], [b, a]])
        {
            if (!isAxisBox(k, pair[1]))
                continue;
            immutable bb = k.bbox(pair[1]);
            try
            {
                auto swept = k.translate(pair[0], bb.min);
                foreach (axis; 0 .. 3)
                {
                    auto v = Vec3(0, 0, 0);
                    v[axis] = bb.size[axis];
                    swept = k.sweepSolid(swept, v);
                }
                return swept;
            }
            catch (KernelException)
            {
            }
        }
    return flat ? minkowski2(k, a, b, ma, mb, pa, pb, span) : minkowski3(k, a, b, ma, mb, pa, pb, span);
}

/// A box with its sides along the axes: six flat faces facing ±X, ±Y, ±Z, as large as its bounding box.
bool isAxisBox(BrepKernel k, Brep b)
{
    auto fs = k.faces(b);
    if (fs.length != 6)
        return false;
    foreach (f; fs)
        if (abs(abs(f.normal.x) + abs(f.normal.y) + abs(f.normal.z) - 1) > 1e-9)
            return false;
    immutable bb = k.bbox(b), boxVolume = bb.size.x * bb.size.y * bb.size.z;
    return boxVolume > 0 && abs(abs(k.volume(b)) - boxVolume) <= 1e-9 * boxVolume;
}

/// A sphere (a disc when flat): every point of its surface (outline) as far
/// from the middle of its exact box, and its exact volume (area) the
/// ball's. A regular polygon has its corners equidistant too: the area
/// tells it apart.
bool isBall(const Vec3[] pts, BBox box, double size, bool flat, out Vec3 centre, out double r)
{
    if (pts.length < 16)
        return false;
    centre = (box.min + box.max) * 0.5;
    r = 0;
    foreach (p; pts)
        r = max(r, (p - centre).length);
    if (r <= 0)
        return false;
    // a disc's inner points (from its triangles) are not on the outline:
    // only the far ones count there
    size_t onRim;
    foreach (p; pts)
    {
        immutable d = (p - centre).length;
        if (abs(d - r) <= 1e-4 * r)
            onRim++;
        else if (!flat)
            return false;
    }
    if (onRim < 16)
        return false;
    immutable ball = flat ? PI * r * r : 4.0 / 3 * PI * r * r * r;
    return abs(abs(size) - ball) <= 1e-3 * ball;
}

private:

Vec3[] hullPoints(Vec3[] pts, Span span)
{
    try
    {
        auto h = convexHull(pts);
        auto r = new Vec3[h.vertexCount];
        foreach (i; 0 .. h.vertexCount)
            r[i] = h.vertex(i);
        return r;
    }
    catch (HullException e)
        throw new HcadError(Code.type, e.msg, span);
}

/// Convex when its hull holds no more than itself; within a thousandth,
/// as a meshed curved surface is not exactly convex at its poles and
/// seams (and its volume may come out negative, by its winding).
bool convex3(const Mesh m, Vec3[] pts)
{
    immutable hv = abs(convexHull(pts).volume), mv = abs(m.volume);
    return hv - mv <= 1e-3 * hv + 1e-9;
}

Vec3[] sums(const Vec3[] a, const Vec3[] b)
{
    auto r = new Vec3[a.length * b.length];
    size_t n;
    foreach (p; a)
        foreach (q; b)
            r[n++] = p + q;
    return r;
}

Brep minkowski3(BrepKernel k, Brep a, Brep b, Mesh ma, Mesh mb, Vec3[] pa, Vec3[] pb, Span span)
{
    immutable ca = convex3(ma, pa), cb = convex3(mb, pb);
    if (!ca && !cb)
        throw new HcadError(Code.type, "minkowski needs one of the two shapes convex (a sphere, a cylinder, a box…)", span);
    if (!cb)
    {
        swap(a, b);
        swap(ma, mb);
        swap(pa, pb);
    }
    auto hb = hullPoints(pb, span);
    if (ca && cb)
        return solidOf(k, sums(hullPoints(pa, span), hb), span);
    // A not convex: its surface swept by B, piece by piece (a convex flat
    // face at once, any other face triangle by triangle), and A moved by a
    // point of B to fill the inside
    Brep[] pieces = [k.translate(a, hb[0])];
    immutable faced = ma.faceStart.length >= 2;
    immutable faceCount = faced ? ma.faceStart.length - 1 : ma.triangleCount;
    // count the pieces first: too many, and the sum is refused before any work
    {
        size_t count;
        foreach (f; 0 .. faceCount)
        {
            immutable t0 = faced ? ma.faceStart[f] : f, t1 = faced ? ma.faceStart[f + 1] : f + 1;
            bool planar = true;
            foreach (t; t0 .. t1)
                planar = planar && triangleNormal(ma, t).dot(triangleNormal(ma, t0)) > 1 - 1e-9;
            count += planar ? 1 : t1 - t0;
        }
        if (count > maxPieces)
            throw new HcadError(Code.limit, format("minkowski of this shape needs %d pieces (at most %d): its curved "
                ~ "faces are swept triangle by triangle. Round it with fillet, or use minkowski on a simpler shape",
                count, maxPieces), span);
    }
    foreach (f; 0 .. faceCount)
    {
        immutable t0 = faced ? ma.faceStart[f] : f, t1 = faced ? ma.faceStart[f + 1] : f + 1;
        if (t1 <= t0)
            continue;
        Vec3[] facePts;
        bool planar = true;
        auto n0 = triangleNormal(ma, t0);
        double faceArea = 0;
        foreach (t; t0 .. t1)
        {
            foreach (j; 0 .. 3)
                facePts ~= ma.vertex(ma.tris[t * 3 + j]);
            planar = planar && triangleNormal(ma, t).dot(n0) > 1 - 1e-9;
            faceArea += triangleArea(ma, t);
        }
        bool convexFace;
        if (planar && t1 - t0 > 1)
        {
            Vec3 o, n;
            if (commonPlane(facePts, o, n))
                convexFace = abs(abs(area2(convexHull2(flatten(facePts, o, n)))) - faceArea) <= 1e-6 * faceArea + 1e-12;
        }
        if (planar && (convexFace || t1 - t0 == 1))
            pieces ~= solidOf(k, sums(facePts, hb), span);
        else
            foreach (t; t0 .. t1)
                pieces ~= solidOf(k, sums([ma.vertex(ma.tris[t * 3]), ma.vertex(ma.tris[t * 3 + 1]),
                    ma.vertex(ma.tris[t * 3 + 2])], hb), span);
    }
    return k.fuseAll(pieces);
}

Brep minkowski2(BrepKernel k, Brep a, Brep b, Mesh ma, Mesh mb, Vec3[] pa, Vec3[] pb, Span span)
{
    Vec3 o, n;
    if (!commonPlane(pa ~ pb, o, n))
        throw new HcadError(Code.type, "minkowski of profiles needs them in one plane", span);
    // in the plane's axes; convex when the hull covers no more than the profile
    auto fa = flatten(pa, o, n), fb = flatten(pb, o, n);
    double areaOf(const Mesh m)
    {
        double s = 0;
        foreach (t; 0 .. m.triangleCount)
            s += triangleArea(m, t);
        return s;
    }
    immutable ca = abs(abs(area2(convexHull2(fa))) - areaOf(ma)) <= 1e-6 * areaOf(ma) + 1e-12;
    immutable cb = abs(abs(area2(convexHull2(fb))) - areaOf(mb)) <= 1e-6 * areaOf(mb) + 1e-12;
    if (!ca && !cb)
        throw new HcadError(Code.type, "minkowski needs one of the two profiles convex (a circle, a rectangle…)", span);
    if (!cb)
    {
        swap(a, b);
        swap(ma, mb);
        swap(fa, fb);
        swap(pa, pb);
    }
    auto hb = convexHull2(fb);
    double[2][] plus(const(double[2])[] p, const(double[2])[] q)
    {
        double[2][] r;
        foreach (x; p)
            foreach (y; q)
                r ~= [x[0] + y[0], x[1] + y[1]];
        return r;
    }
    Brep polygonOf(double[2][] pts)
    {
        auto h = convexHull2(pts);
        if (h.length < 3)
            throw new HcadError(Code.type, "minkowski of flat shapes without area", span);
        // the coordinates are from o, in both shapes: their sums from 2 o
        return placedPolygon(k, h, o * 2, n);
    }
    if (ca && cb)
        return polygonOf(plus(convexHull2(fa), hb));
    // A not convex: each side of its outline swept by B, and A moved by a
    // point of B (the outline: the triangle sides used once)
    Vec3 shift;
    {
        Vec3 axis;
        double angle;
        turnFromZ(n, axis, angle);
        shift = o + turned(Vec3(1, 0, 0), axis, angle) * hb[0][0] + turned(Vec3(0, 1, 0), axis, angle) * hb[0][1];
    }
    Brep[] pieces = [k.translate(a, shift)];
    uint[ulong] uses;
    static ulong edgeKey(uint p, uint q) => cast(ulong) min(p, q) << 32 | max(p, q);
    foreach (t; 0 .. ma.triangleCount)
        foreach (j; 0 .. 3)
            uses[edgeKey(ma.tris[t * 3 + j], ma.tris[t * 3 + (j + 1) % 3])]++;
    size_t outline;
    foreach (count; uses)
        outline += count == 1;
    if (outline > maxPieces)
        throw new HcadError(Code.limit, format("minkowski of this profile needs %d pieces (at most %d): its outline "
            ~ "has too many sides", outline, maxPieces), span);
    auto all = flatten(pa, o, n);   // indices as in ma's vertices
    foreach (e, count; uses)
        if (count == 1)
        {
            immutable p = cast(uint)(e >> 32), q = cast(uint)(e & 0xffff_ffff);
            pieces ~= polygonOf(plus([all[p], all[q]], hb));
        }
    return unionOfProfiles(k, pieces);
}

/// The union of profiles, two at a time and then the results two at a
/// time: the profile union merges each region back into one face (the
/// general fuse would leave the pieces' faces side by side).
Brep unionOfProfiles(BrepKernel k, Brep[] pieces)
{
    while (pieces.length > 1)
    {
        Brep[] next;
        for (size_t i = 0; i < pieces.length; i += 2)
            next ~= i + 1 < pieces.length ? k.boolean(pieces[i], pieces[i + 1], BoolOp.fuse) : pieces[i];
        pieces = next;
    }
    return pieces[0];
}

Vec3 triangleNormal(const Mesh m, size_t t)
{
    auto a = m.vertex(m.tris[t * 3]), b = m.vertex(m.tris[t * 3 + 1]), c = m.vertex(m.tris[t * 3 + 2]);
    auto n = (b - a).cross(c - a);
    return n.length > 0 ? n.normalized : n;
}

double triangleArea(const Mesh m, size_t t)
{
    auto a = m.vertex(m.tris[t * 3]), b = m.vertex(m.tris[t * 3 + 1]), c = m.vertex(m.tris[t * 3 + 2]);
    return (b - a).cross(c - a).length / 2;
}

void swap(T)(ref T a, ref T b)
{
    auto t = a;
    a = b;
    b = t;
}

/// The shadow of a closed solid seen from above: a profile on XY. Every
/// vertical line through the shadow leaves the solid through a surface
/// facing up, so the triangles facing up cover it; within one face of the
/// solid they do not overlap seen from above, and the sides they use once
/// are the outlines of that face's shadow. Those regions joined are the
/// shadow (curved surfaces within the meshing's 0.02 mm). Where they do not
/// join (a face turning from facing up to facing down across it, a twisted
/// prism's sides: near the turn its triangles' shadows fold over each other),
/// the shadow of the whole mesh traced on a fine grid, its outline fitted.
public Brep projectionOf(BrepKernel k, Brep b, Span span)
{
    auto m = k.tessellate(b, 0.02, 0.2).welded;
    try
        return facesShadow(k, m, span);
    catch (KernelException)
    {
    }
    import hackerscad.geom.outlinefit : shadowLoops;
    import std.algorithm : sort;
    immutable bb = k.bbox(b);
    immutable pixel = max(0.01, max(bb.size.x, bb.size.y) / 2000);
    struct Loop
    {
        double[] xy;
        double area;
    }
    Loop[] loops;
    foreach (loop; shadowLoops(m, Vec3(1, 0, 0), Vec3(0, 1, 0), pixel))
    {
        double[] xy;
        foreach (p; loop)
            xy ~= [p[0], p[1]];
        immutable area = loopArea(xy);
        if (xy.length >= 6 && abs(area) > pixel * pixel)
            loops ~= Loop(xy, area);
    }
    if (loops.length == 0)
        throw new HcadError(Code.type, "the solid casts no shadow seen from above", span);
    // the largest first: an outline, the holes in it, an island in a hole…
    loops.sort!((x, y) => abs(x.area) > abs(y.area));
    Brep r;
    try
    {
        foreach (l; loops)
        {
            auto face = fittedLoop(k, l.area > 0 ? l.xy : reversedLoop(l.xy), 1.5 * pixel, true);
            r = r is null ? face : k.boolean(r, face, l.area > 0 ? BoolOp.fuse : BoolOp.cut);
        }
    }
    catch (KernelException e)
        throw new HcadError(Code.kernel, "the shadow of this solid could not be made: " ~ e.msg, span);
    return r;
}

/// The shadows of the faces of mesh `m` (of a closed solid) seen from above, joined: see projectionOf.
private Brep facesShadow(BrepKernel k, const Mesh m, Span span)
{
    immutable faced = m.faceStart.length >= 2;
    immutable faces = faced ? m.faceStart.length - 1 : 1;
    Brep[] regions;
    foreach (f; 0 .. faces)
    {
        immutable t0 = faced ? m.faceStart[f] : 0, t1 = faced ? m.faceStart[f + 1] : m.triangleCount;
        // the directed sides of the triangles facing up
        bool[ulong] sides;
        static ulong key(uint a, uint b) => cast(ulong) a << 32 | b;
        foreach (t; t0 .. t1)
            if (triangleNormal(m, t).z > 1e-9)
                foreach (j; 0 .. 3)
                    sides[key(m.tris[t * 3 + j], m.tris[t * 3 + (j + 1) % 3])] = true;
        if (sides.length == 0)
            continue;
        // the outline: sides without their reverse, chained into loops
        uint[][uint] next;
        foreach (s, _; sides)
        {
            immutable a = cast(uint)(s >> 32), c = cast(uint)(s & 0xffff_ffff);
            if (key(c, a) !in sides)
                next[a] ~= c;
        }
        Brep[] outer, holes;
        while (next.length)
        {
            uint start = next.byKey.front, at = start;
            double[] xy;
            do
            {
                auto p = m.vertex(at);
                xy ~= [p.x, p.y];
                auto outs = next[at];
                immutable to = outs[$ - 1];
                if (outs.length == 1)
                    next.remove(at);
                else
                    next[at] = outs[0 .. $ - 1];
                at = to;
            }
            while (at != start && at in next);
            if (xy.length < 6)
                continue;
            immutable area = loopArea(xy);
            if (abs(area) < 1e-12)
                continue;
            (area > 0 ? outer : holes) ~= fittedLoop(k, xy, 0.02, false);
        }
        if (outer.length == 0)
            continue;
        auto region = unionOfProfiles(k, outer);
        if (holes.length)
            region = k.boolean(region, unionOfProfiles(k, holes), BoolOp.cut);
        regions ~= region;
    }
    if (regions.length == 0)
        throw new HcadError(Code.type, "the solid casts no shadow seen from above", span);
    return unionOfProfiles(k, regions);
}

/// Twice the signed area of a loop (x y of its points): positive counter-clockwise.
private double loopArea(const double[] xy)
{
    double area = 0;
    for (size_t i = 0; i + 1 < xy.length; i += 2)
    {
        immutable j = (i + 2) % xy.length;
        area += xy[i] * xy[j + 1] - xy[j] * xy[i + 1];
    }
    return area;
}

/// A loop (x y of its points) the other way round.
private double[] reversedLoop(const double[] xy)
{
    double[] r;
    for (size_t i = xy.length; i >= 2; i -= 2)
        r ~= [xy[i - 2], xy[i - 1]];
    return r;
}

/// A loop of a shadow (x y of its points) as a face: its points as lines
/// and arcs within `tol` of them, as a section's outline is read, not as
/// hundreds of tiny segments (a sweep of those would crawl); the polygon if
/// that fails. `traced`: the points are a grid's (shadowLoops).
private Brep fittedLoop(BrepKernel k, double[] xy, double tol, bool traced)
{
    import std.math : atan2, cos, sin;
    import hackerscad.geom.outlinefit : fit, P2, withoutSlivers;
    P2[] pts;
    for (size_t i = 0; i + 1 < xy.length; i += 2)
        pts ~= [xy[i], xy[i + 1]];
    // the mesh's facets stand at most 0.02 mm off the surface: an arc of facets standing further
    // off their chords is a polygon whose corners happen to lie on a circle (a trapezoid's)
    auto els = withoutSlivers(fit(pts, tol, traced, traced ? double.infinity : 3 * tol));
    if (els.length == 0)
        return k.polygon(xy);
    OutlineSeg[] segs;
    foreach (e; els)
    {
        if (e.circle)
            segs ~= OutlineSeg(OutlineSeg.Kind.ellipse, e.center[0], e.center[1], e.radius, e.radius, 0);
        else if (e.arc)
        {
            immutable a = atan2(e.from[1] - e.center[1], e.from[0] - e.center[0]) + e.sweep / 2;
            segs ~= OutlineSeg(OutlineSeg.Kind.arc, e.from[0], e.from[1], e.to[0], e.to[1],
                e.center[0] + e.radius * cos(a), e.center[1] + e.radius * sin(a));
        }
        else
            segs ~= OutlineSeg(OutlineSeg.Kind.line, e.from[0], e.from[1], e.to[0], e.to[1]);
    }
    segs ~= OutlineSeg(OutlineSeg.Kind.end);
    try
        return k.outline(segs);
    catch (KernelException)
        return k.polygon(xy);
}

/// The shadow of `b` on a plane, cast along its normal: a profile lying
/// in the plane.
public Brep projectionOn(BrepKernel k, Brep b, Vec3 origin, Vec3 normal, Span span)
{
    Vec3 axis;
    double angle;
    turnFromZ(normal.normalized, axis, angle);
    // the plane brought onto XY, the shadow taken there and put back
    auto s = k.translate(b, -origin);
    if (angle > 1e-12)
        s = k.rotate(s, axis, -angle);
    auto r = projectionOf(k, s, span);
    if (angle > 1e-12)
        r = k.rotate(r, axis, angle);
    return k.translate(r, origin);
}

/// `b` with its holes, pockets and cavities filled: its shadows seen along x,
/// y and z, each without the holes in it (and 0.02 mm inside its outline),
/// pulled across it and intersected.
/// What it has and `b` has not are `b`'s voids, as a solid.
public Brep shapeOfShadows(BrepKernel k, Brep b, Span span) => pulledAcross(k, shadowsOf(k, b, span), 0.02);

/// The voids of `part` and of its copy `copy`, both in `part` filled from its shadows (shapeOfShadows): [the
/// copy's, the part's]. A part that comes from a mesh has facets up to some hundredths of a millimetre off the
/// curves its shadows are pulled along, and where the two run into each other OpenCascade gives up: the shape is
/// then made again a little smaller, its outlines as arcs or as they were traced, until one can be cut.
public Brep[2] voidsOf(BrepKernel k, Brep copy, Brep part, Span span)
{
    auto shadows = shadowsOf(k, part, span);
    static immutable insets = [0.1, 0.05, 0.15, 0.02];
    foreach (i, inset; insets)
        try
        {
            auto filled = pulledAcross(k, shadows, inset);
            // the part first: a mesh is what fails, and then the copy need not be cut
            auto ofPart = k.boolean(filled, part, BoolOp.cut);
            return [k.boolean(filled, copy, BoolOp.cut), ofPart];
        }
        catch (KernelException e)
        {
            if (i + 1 == insets.length)
                throw e;
        }
    assert(0);
}

/// The outlines of a part's shadow along one axis, its holes left out, and how it lies.
private struct Shadow
{
    double[][] outlines;   /// x y of the points of each, on XY
    Vec3 axis;             /// the part was turned about it by `angle` to bring the view onto z
    double angle;
    double from, height;   /// where the turned part starts along z, and how tall it is
    double pixel;          /// of the grid it was traced on
}

private Shadow[3] shadowsOf(BrepKernel k, Brep b, Span span)
{
    import std.algorithm : sort;
    import std.math : PI_2;
    import hackerscad.geom.outlinefit : shadowLoops;
    Shadow[3] r;
    auto m = k.tessellate(b, 0.02, 0.2).welded;
    // each view turned onto z: from above as it is, x and y turned up
    foreach (vi, turn; [Vec3(0, 0, 0), Vec3(0, -PI_2, 0), Vec3(PI_2, 0, 0)])
    {
        immutable axis = turn.y != 0 ? Vec3(0, 1, 0) : Vec3(1, 0, 0), angle = turn.x + turn.y;
        // the plane's axes and its normal on the part as it lies: turned back
        Vec3 back(Vec3 p) => angle == 0 ? p : turned(p, axis, -angle);
        immutable u = back(Vec3(1, 0, 0)), v = back(Vec3(0, 1, 0)), n = back(Vec3(0, 0, 1));
        Vec3 lo = Vec3(double.infinity, double.infinity, double.infinity), hi = -lo;
        foreach (i; 0 .. m.vertexCount)
        {
            immutable p = m.vertex(i), q = Vec3(p.dot(u), p.dot(v), p.dot(n));
            lo = Vec3(min(lo.x, q.x), min(lo.y, q.y), min(lo.z, q.z));
            hi = Vec3(max(hi.x, q.x), max(hi.y, q.y), max(hi.z, q.z));
        }
        // traced on a grid, one outline round each piece of the shadow: the shadows of the part's faces joined
        // (projectionOf) leave, for a mesh, slivers side by side that do not join
        immutable pixel = max(0.01, max(hi.x - lo.x, hi.y - lo.y) / 2000);
        double[][] outer;
        foreach (loop; shadowLoops(m, u, v, pixel))
        {
            double[] xy;
            foreach (p; loop)
                xy ~= [p[0], p[1]];
            if (xy.length >= 6 && loopArea(xy) > 100 * pixel * pixel)
                outer ~= xy;
        }
        if (outer.length == 0)
            throw new HcadError(Code.type, "the solid casts no shadow", span);
        // one inside another (what stands in a hole of the shadow) adds nothing once the hole is filled
        outer.sort!((x, y) => loopArea(x) > loopArea(y));
        double[][] kept;
        foreach (o; outer)
        {
            bool covered;
            foreach (q; kept)
                covered = covered || liesIn(o, q);
            if (!covered)
                kept ~= o;
        }
        r[vi] = Shadow(kept, axis, angle, lo.z, hi.z - lo.z, pixel);
    }
    return r;
}

/// Whether outline `a` (x y of its points) is inside `b`: outlines traced on one grid, that never cross.
private bool liesIn(const double[] a, const double[] b)
{
    immutable x = a[0], y = a[1];
    bool inside;
    for (size_t p = 0, q = b.length - 2; p + 1 < b.length; q = p, p += 2)
        if ((b[p + 1] > y) != (b[q + 1] > y)
            && x < (b[q] - b[p]) * (y - b[p + 1]) / (b[q + 1] - b[p + 1]) + b[p])
            inside = !inside;
    return inside;
}

/// The three shadows, `inset` inside their outlines (`arcs`: read as lines and arcs, not point by point), pulled
/// across the part and intersected.
private Brep pulledAcross(BrepKernel k, const Shadow[3] shadows, double inset)
{
    Brep shape;
    foreach (ref s; shadows)
    {
        Brep[] filled;
        foreach (xy; s.outlines)
            filled ~= fittedLoop(k, xy.dup, 1.5 * s.pixel, true);
        // a hair inside: its sides would lie on the part's own faces, and cutting one from the other would
        // leave slivers of them
        auto outline = k.profileOffset(unionOfProfiles(k, filled), -inset);
        auto prism = k.translate(k.extrude(outline, s.height + 2, 0), Vec3(0, 0, s.from - 1));
        if (s.angle != 0)
            prism = k.rotate(prism, s.axis, -s.angle);
        shape = shape is null ? prism : k.boolean(shape, prism, BoolOp.common);
    }
    return shape;
}

/// A profile on XY from closed outlines (from a drawing): an outline inside
/// an even number of others is filled, inside an odd number it is a hole.
public Brep profileOfLoops(BrepKernel k, double[2][][] loops, Span span, const(Round)[] rounds = null)
{
    static bool inside(const(double[2])[] poly, double[2] p)
    {
        bool r;
        for (size_t i = 0, j = poly.length - 1; i < poly.length; j = i++)
            if ((poly[i][1] > p[1]) != (poly[j][1] > p[1])
                && p[0] < (poly[j][0] - poly[i][0]) * (p[1] - poly[i][1]) / (poly[j][1] - poly[i][1]) + poly[i][0])
                r = !r;
        return r;
    }
    // a point well inside each outline: the middle of a side, nudged in
    double[2] probe(const(double[2])[] l)
    {
        immutable a = l[0], b = l[1];
        immutable dx = b[0] - a[0], dy = b[1] - a[1], len = (dx * dx + dy * dy) ^^ 0.5;
        immutable double[2] m = [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2];
        immutable e = max(1e-6, len * 1e-4);
        double[2] q = [m[0] - dy / len * e, m[1] + dx / len * e];
        double[2] other = [m[0] + dy / len * e, m[1] - dx / len * e];
        return inside(l, q) ? q : other;
    }
    const(double[2])[][] good;
    Round[] goodRounds;
    foreach (i, l; loops)
        if (l.length >= 3 && abs(area2(l)) > 1e-9)
        {
            good ~= l;
            goodRounds ~= i < rounds.length ? rounds[i] : Round.init;
        }
    if (good.length == 0)
        throw new HcadError(Code.import_, "the drawing has no outlines with an area", span);
    // depth: how many other outlines each one is inside
    auto depth = new size_t[good.length];
    foreach (i, l; good)
    {
        immutable p = probe(l);
        foreach (j, o; good)
            if (i != j && inside(o, p))
                depth[i]++;
    }
    Brep polygonOf(size_t i)
    {
        // a whole circle or ellipse: the curve itself
        immutable r = goodRounds[i];
        if (r.rx > 0 && r.ry > 0)
        {
            auto e = abs(r.rx - r.ry) <= 1e-9 * r.rx ? k.circle(r.rx) : k.ellipse(r.rx, r.ry);
            if (abs(r.angle) > 1e-12 && abs(r.rx - r.ry) > 1e-9 * r.rx)
                e = k.rotate(e, Vec3(0, 0, 1), r.angle);
            return k.translate(e, Vec3(r.cx, r.cy, 0));
        }
        auto l = good[i];
        double[] xy;
        foreach (p; l)
            xy ~= [p[0], p[1]];
        try
            return k.polygon(xy);
        catch (Exception e)
            throw new HcadError(Code.import_, "an outline of the drawing crosses itself: " ~ e.msg, span);
    }
    Brep[] regions;
    foreach (i, l; good)
    {
        if (depth[i] % 2)
            continue;
        auto region = polygonOf(i);
        Brep[] holes;
        foreach (j, o; good)
            if (depth[j] == depth[i] + 1 && inside(l, probe(o)))
                holes ~= polygonOf(j);
        if (holes.length)
            region = k.boolean(region, unionOfProfiles(k, holes), BoolOp.cut);
        regions ~= region;
    }
    return unionOfProfiles(k, regions);
}
