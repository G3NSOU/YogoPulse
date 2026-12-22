#!/usr/bin/env python3
"""Export layered orthographic PNGs, layout-manifest.json, and low-poly 3D
fluted-glass dot-matrix close-up (.usdz) from YOGO75_Pro_Silver_V3.blend.

Read-only with respect to the source .blend file.
"""

import json
import math
import os
import re
import sys

import bmesh
import bpy
import mathutils

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.dirname(SCRIPT_DIR)
SOURCE_BLEND = os.environ.get("YOGO_SOURCE_BLEND", "")
OUT_DIR = os.environ.get(
    "YOGO_ASSET_OUT_DIR",
    os.path.join(REPO_ROOT, "Resources", "KeyboardAssets"),
)

RES_X = 2000
RES_Y = 760
CAM_X = 0.0
CAM_Y = 0.0
CAM_Z = 400.0
ORTHO_SCALE = 368.0
SPAN_X = ORTHO_SCALE
SPAN_Y = ORTHO_SCALE * (RES_Y / RES_X)


def world_bbox(obj):
    pts = [obj.matrix_world @ mathutils.Vector(c) for c in obj.bound_box]
    return (
        min(p.x for p in pts),
        max(p.x for p in pts),
        min(p.y for p in pts),
        max(p.y for p in pts),
        min(p.z for p in pts),
        max(p.z for p in pts),
    )


def merge_bboxes(objs):
    boxes = [world_bbox(o) for o in objs if o is not None and o.type == "MESH"]
    return (
        min(b[0] for b in boxes),
        max(b[1] for b in boxes),
        min(b[2] for b in boxes),
        max(b[3] for b in boxes),
        min(b[4] for b in boxes),
        max(b[5] for b in boxes),
    )


def bbox_to_norm_rect(bbox):
    min_x, max_x, min_y, max_y, _, _ = bbox
    x0 = (min_x - CAM_X) / SPAN_X + 0.5
    x1 = (max_x - CAM_X) / SPAN_X + 0.5
    # Blender +Y is top; SwiftUI +Y is bottom
    y0 = 0.5 - (max_y - CAM_Y) / SPAN_Y
    y1 = 0.5 - (min_y - CAM_Y) / SPAN_Y
    return {
        "x": round(x0, 6),
        "y": round(y0, 6),
        "width": round(x1 - x0, 6),
        "height": round(y1 - y0, 6),
    }


def padded_pixel_crop(bbox, pad_mm=2.5, force_square_center=None):
    min_x, max_x, min_y, max_y, _, _ = bbox
    if force_square_center is not None:
        cx, cy = force_square_center
        half = max(cx - min_x, max_x - cx, cy - min_y, max_y - cy) + pad_mm
        min_x, max_x = cx - half, cx + half
        min_y, max_y = cy - half, cy + half
    else:
        min_x -= pad_mm
        max_x += pad_mm
        min_y -= pad_mm
        max_y += pad_mm

    # Snap to exact integer pixels in Blender image coordinates (origin bottom-left)
    u0 = max(0.0, (min_x - CAM_X) / SPAN_X + 0.5)
    u1 = min(1.0, (max_x - CAM_X) / SPAN_X + 0.5)
    v_bottom = max(0.0, (min_y - CAM_Y) / SPAN_Y + 0.5)
    v_top = min(1.0, (max_y - CAM_Y) / SPAN_Y + 0.5)

    px0 = int(math.floor(u0 * RES_X))
    px1 = int(math.ceil(u1 * RES_X))
    py0_bl = int(math.floor(v_bottom * RES_Y))
    py1_bl = int(math.ceil(v_top * RES_Y))

    b_min_x = px0 / RES_X
    b_max_x = px1 / RES_X
    b_min_y = py0_bl / RES_Y
    b_max_y = py1_bl / RES_Y

    # Equivalent SwiftUI top-left normalized rect
    swift_rect = {
        "x": round(b_min_x, 6),
        "y": round(1.0 - b_max_y, 6),
        "width": round(b_max_x - b_min_x, 6),
        "height": round(b_max_y - b_min_y, 6),
    }
    return (b_min_x, b_max_x, b_min_y, b_max_y), swift_rect


def setup_cycles(scene, samples=48):
    scene.render.engine = "CYCLES"
    prefs = bpy.context.preferences.addons.get("cycles")
    if prefs:
        cp = prefs.preferences
        cp.compute_device_type = "METAL"
        cp.get_devices()
        has_gpu = False
        for d in cp.devices:
            if d.type == "METAL":
                d.use = True
                has_gpu = True
            else:
                d.use = False
        scene.cycles.device = "GPU" if has_gpu else "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_adaptive_sampling = True
    scene.cycles.adaptive_threshold = 0.02
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 8
    scene.cycles.diffuse_bounces = 4
    scene.cycles.glossy_bounces = 4
    scene.cycles.transmission_bounces = 8
    scene.cycles.transparent_max_bounces = 8
    scene.render.film_transparent = True
    scene.cycles.film_transparent_glass = True
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    scene.render.image_settings.color_depth = "8"
    scene.render.image_settings.compression = 85
    scene.render.resolution_x = RES_X
    scene.render.resolution_y = RES_Y
    scene.render.resolution_percentage = 100


def create_ortho_camera(scene):
    cam_data = bpy.data.cameras.new("ExportOrthoCam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = ORTHO_SCALE
    cam_data.clip_start = 1.0
    cam_data.clip_end = 1000.0
    cam_obj = bpy.data.objects.new("ExportOrthoCam", cam_data)
    cam_obj.location = (CAM_X, CAM_Y, CAM_Z)
    cam_obj.rotation_euler = (0.0, 0.0, 0.0)
    scene.collection.objects.link(cam_obj)
    scene.camera = cam_obj
    return cam_obj


def set_render_visibility(visible_set):
    for obj in bpy.data.objects:
        if obj.type in ("LIGHT", "CAMERA"):
            continue
        is_vis = obj.name in visible_set
        obj.hide_render = not is_vis
        obj.hide_viewport = not is_vis


def set_border(scene, border=None):
    if border is None:
        scene.render.use_border = False
        scene.render.use_crop_to_border = False
    else:
        b_min_x, b_max_x, b_min_y, b_max_y = border
        scene.render.use_border = True
        scene.render.use_crop_to_border = True
        scene.render.border_min_x = b_min_x
        scene.render.border_max_x = b_max_x
        scene.render.border_min_y = b_min_y
        scene.render.border_max_y = b_max_y


def render_to(scene, path):
    scene.render.filepath = path
    bpy.ops.render.render(write_still=True)
    print(f"RENDERED: {os.path.basename(path)} ({os.path.getsize(path)} bytes)")


def configure_lighting(base_energies, mode):
    # mode == "dark" yields moody space-silver anodized studio look so RGB backlight pops;
    # mode == "light" yields crisp daylight Apple-product studio look.
    scale = {"dark": {"Silk": 0.42, "Strip": 0.52, "Rim": 0.65}, "light": {"Silk": 0.92, "Strip": 0.95, "Rim": 0.90}}[mode]
    for name, base_energy in base_energies.items():
        obj = bpy.data.objects.get(name)
        if obj and obj.type == "LIGHT":
            obj.data.energy = base_energy * scale.get(name, 0.7)
    world = bpy.context.scene.world
    if world and world.use_nodes:
        for node in world.node_tree.nodes:
            if node.type == "BACKGROUND":
                if mode == "dark":
                    node.inputs[0].default_value = (0.04, 0.048, 0.065, 1.0)
                    node.inputs[1].default_value = 0.55
                else:
                    node.inputs[0].default_value = (0.78, 0.82, 0.88, 1.0)
                    node.inputs[1].default_value = 0.90


def stem_index(stem_name):
    if stem_name == "Stem":
        return 0
    m = re.match(r"^Stem\.(\d+)$", stem_name)
    if m:
        return int(m.group(1))
    return None


def collect_manifest_and_groups():
    key_rects = {}
    keycap_names = set()
    legend_names = set()

    for obj in bpy.data.objects:
        if obj.name.startswith("Key • "):
            keycap_names.add(obj.name)
            idx = None
            for child in obj.children:
                if child.name.startswith("Legend • "):
                    legend_names.add(child.name)
                si = stem_index(child.name)
                if si is not None:
                    idx = si
            if idx is None:
                raise RuntimeError(f"Keycap {obj.name} has no Stem child!")
            key_rects[idx] = bbox_to_norm_rect(world_bbox(obj))

    if len(key_rects) != 84 or set(key_rects.keys()) != set(range(84)):
        raise RuntimeError(f"Expected 84 keys 0..83, got {len(key_rects)}")

    led_rects = []
    led_names = set()
    for row in range(1, 7):
        for col in range(1, 7):
            name = f"LED {row}.{col}"
            obj = bpy.data.objects.get(name)
            if obj is None:
                raise RuntimeError(f"Missing {name}")
            led_names.add(name)
            led_rects.append(bbox_to_norm_rect(world_bbox(obj)))

    glass_obj = bpy.data.objects["Fluted glass • 24 horizontal reeds"]
    glass_bbox = world_bbox(glass_obj)
    glass_border, glass_crop_rect = padded_pixel_crop(glass_bbox, pad_mm=2.2)

    # Identify glass-area hardware (bolts, standoffs, sockets inside pixel collection)
    pixel_col = bpy.data.collections["03   /   Pixel • 6 × 6"]
    glass_group_names = {
        o.name
        for o in pixel_col.objects
        if o.name != "Pixel substrate" and not o.name.startswith("LED ")
    }

    dial_objs = [bpy.data.objects[n] for n in ("DIAL   |   rotate Z", "Dial face", "Position")]
    dial_pivot = bpy.data.objects["DIAL   |   rotate Z"].matrix_world.translation
    dial_bbox = merge_bboxes(dial_objs)
    dial_border, dial_crop_rect = padded_pixel_crop(
        dial_bbox, pad_mm=2.2, force_square_center=(dial_pivot.x, dial_pivot.y)
    )

    m1_objs = [bpy.data.objects[n] for n in ("M1", "Marker")]
    m1_bbox = merge_bboxes(m1_objs)
    m1_border, m1_crop_rect = padded_pixel_crop(m1_bbox, pad_mm=2.0)

    m2_objs = [bpy.data.objects[n] for n in ("M2", "Marker.001")]
    m2_bbox = merge_bboxes(m2_objs)
    m2_border, m2_crop_rect = padded_pixel_crop(m2_bbox, pad_mm=2.0)

    chassis_names = {
        "CNC Unibody",
        "Plate",
        "YOGO 75",
        "Line 1",
        "Line 2",
        "Design credit",
        "Pixel substrate",
        "Recess",
        "Turned seat",
        "Axle",
        "Key well",
        "Key well.001",
    }

    manifest = {
        "imageWidth": RES_X,
        "imageHeight": RES_Y,
        "keys": [key_rects[i] for i in range(84)],
        "pixels": led_rects,
        "dotMatrixGlass": bbox_to_norm_rect(glass_bbox),
        "dotMatrixGlassOverlay": glass_crop_rect,
        "dial": bbox_to_norm_rect(dial_bbox),
        "dialOverlay": dial_crop_rect,
        "sideUpper": bbox_to_norm_rect(m1_bbox),
        "sideUpperOverlay": m1_crop_rect,
        "sideLower": bbox_to_norm_rect(m2_bbox),
        "sideLowerOverlay": m2_crop_rect,
    }

    groups = {
        "chassis": chassis_names,
        "keycaps": keycap_names | legend_names,
        "glass": glass_group_names,
        "dial": {o.name for o in dial_objs},
        "m1": {o.name for o in m1_objs},
        "m2": {o.name for o in m2_objs},
    }
    borders = {
        "glass": glass_border,
        "dial": dial_border,
        "m1": m1_border,
        "m2": m2_border,
    }
    return manifest, groups, borders


def export_closeup_usdz(out_path):
    """Build an ultra-lightweight (~5k-7k tris) standalone USDZ containing ONLY
    the top-right 6×6 dot-matrix + 24-reed fluted glass + 4 bolts + corner bezel."""
    bpy.ops.wm.open_mainfile(filepath=SOURCE_BLEND)

    glass_src = bpy.data.objects["Fluted glass • 24 horizontal reeds"]
    glass_bbox = world_bbox(glass_src)
    cx = (glass_bbox[0] + glass_bbox[1]) * 0.5
    cy = (glass_bbox[2] + glass_bbox[3]) * 0.5
    cz = glass_bbox[4]  # bottom of fluted glass (~13.63 mm)

    pixel_col = bpy.data.collections["03   /   Pixel • 6 × 6"]
    keep_names = set()
    led_centers = {}
    for row in range(1, 7):
        for col in range(1, 7):
            idx = (row - 1) * 6 + (col - 1)
            o = bpy.data.objects[f"LED {row}.{col}"]
            b = world_bbox(o)
            led_centers[idx] = (
                (b[0] + b[1]) * 0.5,
                (b[2] + b[3]) * 0.5,
                (b[4] + b[5]) * 0.5,
                b[1] - b[0],
                b[3] - b[2],
                max(0.4, b[5] - b[4]),
            )

    for o in pixel_col.objects:
        if o.type == "MESH" and not o.name.startswith("LED "):
            keep_names.add(o.name)

    # Delete every unrelated object so the USDZ contains zero off-screen geometry
    for o in list(bpy.data.objects):
        if o.name not in keep_names:
            bpy.data.objects.remove(o, do_unlink=True)

    # Clear parents while keeping world transforms, then center & scale mm -> meters
    scale = 0.001  # 1 mm -> 0.001 m (~32.4 mm glass -> 3.24 cm in RealityKit)
    root = bpy.data.objects.new("YogoDotMatrixRoot", None)
    bpy.context.scene.collection.objects.link(root)

    for o in list(bpy.data.objects):
        if o == root or o.type != "MESH":
            continue
        mw = o.matrix_world.copy()
        o.parent = None
        o.matrix_world = mw
        # Apply transform into mesh vertices centered around (cx, cy, cz) and scaled to meters
        mesh = o.data.copy()
        o.data = mesh
        for v in mesh.vertices:
            wp = mw @ v.co
            v.co = mathutils.Vector(((wp.x - cx) * scale, (wp.y - cy) * scale, (wp.z - cz) * scale))
        o.matrix_world = mathutils.Matrix.Identity(4)
        mesh.update()
        o.parent = root

        # Lightly simplify heavy screws/standoffs/fluted glass while keeping reeds crisp
        if o.name.startswith("Bolt") or o.name.startswith("Standoff") or o.name.startswith("Socket"):
            if len(mesh.polygons) > 120:
                mod = o.modifiers.new("DecimateLite", "DECIMATE")
                mod.ratio = 0.20
                bpy.context.view_layer.objects.active = o
                bpy.ops.object.modifier_apply(modifier=mod.name)

    # Rename fluted glass cleanly so Swift code can locate it deterministically
    glass_obj = bpy.data.objects["Fluted glass • 24 horizontal reeds"]
    glass_obj.name = "FlutedGlass"
    if glass_obj.data.materials:
        glass_obj.data.materials[0].name = "FlutedGlassMat"

    # Build sleek anodized silver corner bezel tile around the dot-matrix recess (~40x40x3.2 mm)
    bezel_mesh = bpy.data.meshes.new("SilverBezelTile")
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co.x *= 39.2 * scale
        v.co.y *= 39.2 * scale
        v.co.z = (v.co.z * 3.0 - 2.95) * scale  # sits right under Pixel substrate (-1.6mm)
    bmesh.ops.bevel(
        bm,
        geom=list(bm.edges),
        offset=1.4 * scale,
        segments=3,
        affect="EDGES",
        clamp_overlap=True,
    )
    bm.to_mesh(bezel_mesh)
    bm.free()
    bezel_obj = bpy.data.objects.new("SilverBezel", bezel_mesh)
    bpy.context.scene.collection.objects.link(bezel_obj)
    bezel_obj.parent = root

    silver_mat = bpy.data.materials.new("AnodizedSilverMat")
    silver_mat.use_nodes = True
    bsdf = silver_mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs["Base Color"].default_value = (0.76, 0.78, 0.81, 1.0)
        bsdf.inputs["Metallic"].default_value = 0.85
        bsdf.inputs["Roughness"].default_value = 0.28
    bezel_obj.data.materials.append(silver_mat)

    # Create 36 ultra-lightweight flat LED boxes (12 tris each = 432 tris total!)
    for idx in range(36):
        lx, ly, lz, w, h, d = led_centers[idx]
        led_mesh = bpy.data.meshes.new(f"LED_{idx:02d}_Mesh")
        bm = bmesh.new()
        bmesh.ops.create_cube(bm, size=1.0)
        for v in bm.verts:
            v.co.x = (v.co.x * w * 0.94 + (lx - cx)) * scale
            v.co.y = (v.co.y * h * 0.94 + (ly - cy)) * scale
            v.co.z = (v.co.z * d + (lz - cz)) * scale
        bm.to_mesh(led_mesh)
        bm.free()

        led_obj = bpy.data.objects.new(f"LED_{idx:02d}", led_mesh)
        bpy.context.scene.collection.objects.link(led_obj)
        led_obj.parent = root

        mat = bpy.data.materials.new(f"LED_Mat_{idx:02d}")
        mat.use_nodes = True
        bsdf = mat.node_tree.nodes.get("Principled BSDF")
        if bsdf:
            bsdf.inputs["Base Color"].default_value = (0.06, 0.07, 0.09, 1.0)
            bsdf.inputs["Roughness"].default_value = 0.35
            if "Emission Color" in bsdf.inputs:
                bsdf.inputs["Emission Color"].default_value = (0.0, 0.0, 0.0, 1.0)
            if "Emission Strength" in bsdf.inputs:
                bsdf.inputs["Emission Strength"].default_value = 0.0
        led_obj.data.materials.append(mat)

    # Count total triangles
    total_tris = 0
    for o in bpy.data.objects:
        if o.type == "MESH":
            o.data.calc_loop_triangles()
            total_tris += len(o.data.loop_triangles)
    print(f"USDZ_TOTAL_TRIANGLES: {total_tris} across {sum(1 for o in bpy.data.objects if o.type == 'MESH')} meshes")

    # Export USDZ (Z-up -> RealityKit handles USD upAxis automatically)
    bpy.ops.wm.usd_export(
        filepath=out_path,
        selected_objects_only=False,
        export_animation=False,
        export_hair=False,
        export_uvmaps=True,
        export_normals=True,
        export_materials=True,
        generate_preview_surface=True,
    )
    print(f"EXPORTED_USDZ: {out_path} ({os.path.getsize(out_path)} bytes)")


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    if "--usdz-only" in sys.argv:
        export_closeup_usdz(os.path.join(OUT_DIR, "dotmatrix-closeup.usdz"))
        print("USDZ_ONLY_EXPORTED")
        return
    bpy.ops.wm.open_mainfile(filepath=SOURCE_BLEND)
    scene = bpy.context.scene
    setup_cycles(scene, samples=48)
    create_ortho_camera(scene)

    manifest, groups, borders = collect_manifest_and_groups()
    manifest_path = os.path.join(OUT_DIR, "layout-manifest.json")
    with open(manifest_path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2)
    print(f"WROTE_MANIFEST: {manifest_path}")

    base_energies = {
        o.name: o.data.energy for o in bpy.data.objects if o.type == "LIGHT"
    }

    for mode in ("dark", "light"):
        configure_lighting(base_energies, mode)

        # Full chassis
        set_border(scene, None)
        set_render_visibility(groups["chassis"])
        render_to(scene, os.path.join(OUT_DIR, f"chassis-{mode}.png"))

        # Transparent-seam keycaps + legends
        set_border(scene, None)
        set_render_visibility(groups["keycaps"])
        render_to(scene, os.path.join(OUT_DIR, f"keycaps-{mode}.png"))

        # Moving rotary dial sprite (cropped around exact pivot)
        set_border(scene, borders["dial"])
        set_render_visibility(groups["dial"])
        render_to(scene, os.path.join(OUT_DIR, f"dial-{mode}.png"))

        # Moving M1 (upper white) & M2 (lower black) sprites
        set_border(scene, borders["m1"])
        set_render_visibility(groups["m1"])
        render_to(scene, os.path.join(OUT_DIR, f"side-m1-{mode}.png"))

        set_border(scene, borders["m2"])
        set_render_visibility(groups["m2"])
        render_to(scene, os.path.join(OUT_DIR, f"side-m2-{mode}.png"))

    # Fluted glass + 4 hex bolts overlay (crisp specular highlights)
    configure_lighting(base_energies, "light")
    set_border(scene, borders["glass"])
    set_render_visibility(groups["glass"])
    render_to(scene, os.path.join(OUT_DIR, "glass-overlay.png"))

    # Standalone low-poly 3D close-up USDZ
    export_closeup_usdz(os.path.join(OUT_DIR, "dotmatrix-closeup.usdz"))
    print("ALL_ASSETS_EXPORTED")


if __name__ == "__main__":
    main()
