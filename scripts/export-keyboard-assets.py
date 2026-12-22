#!/usr/bin/env python3
"""Export layered orthographic PNGs, layout-manifest.json, and orthographic
close-up CNC bezel + 4-bolt overlay PNGs from YOGO75_Pro_Silver_V3.blend.

Read-only with respect to the source .blend file.
"""

import json
import math
import os
import re
import sys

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


CLOSEUP_RES = 640
CLOSEUP_ORTHO_SCALE = 36.2


def export_closeup_bezel(out_dir):
    """Render fixed orthographic top-down close-up PNGs (dark & light) of ONLY
    the CNC anodized silver surround + 4 matte-black hex socket bolts around the
    32.4mm fluted glass cutout (punched cleanly via Cycles Holdout shader).

    Returns (closeUpGlassRect, closeUpCavityRect) in normalized top-left coordinates.
    """
    bpy.ops.wm.open_mainfile(filepath=SOURCE_BLEND)
    scene = bpy.context.scene
    setup_cycles(scene, samples=64)
    scene.render.resolution_x = CLOSEUP_RES
    scene.render.resolution_y = CLOSEUP_RES
    scene.render.use_border = False
    scene.render.use_crop_to_border = False

    glass_obj = bpy.data.objects["Fluted glass • 24 horizontal reeds"]
    substrate_obj = bpy.data.objects["Pixel substrate"]
    glass_bbox = world_bbox(glass_obj)
    sub_bbox = world_bbox(substrate_obj)

    cx = (glass_bbox[0] + glass_bbox[1]) * 0.5
    cy = (glass_bbox[2] + glass_bbox[3]) * 0.5

    cam_data = bpy.data.cameras.new("CloseUpOrthoCam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = CLOSEUP_ORTHO_SCALE
    cam_data.clip_start = 1.0
    cam_data.clip_end = 1000.0
    cam_obj = bpy.data.objects.new("CloseUpOrthoCam", cam_data)
    cam_obj.location = (cx, cy, 400.0)
    cam_obj.rotation_euler = (0.0, 0.0, 0.0)
    scene.collection.objects.link(cam_obj)
    scene.camera = cam_obj

    def closeup_norm_rect(bbox):
        x0 = (bbox[0] - cx) / CLOSEUP_ORTHO_SCALE + 0.5
        x1 = (bbox[1] - cx) / CLOSEUP_ORTHO_SCALE + 0.5
        y0 = 0.5 - (bbox[3] - cy) / CLOSEUP_ORTHO_SCALE
        y1 = 0.5 - (bbox[2] - cy) / CLOSEUP_ORTHO_SCALE
        return {
            "x": round(x0, 6),
            "y": round(y0, 6),
            "width": round(x1 - x0, 6),
            "height": round(y1 - y0, 6),
        }

    glass_rect = closeup_norm_rect(glass_bbox)
    cavity_rect = closeup_norm_rect(sub_bbox)

    # Replace fluted glass material with pure Cycles Holdout so the exact
    # rounded-square glass aperture becomes crisp anti-aliased alpha=0 while
    # still casting natural contact AO onto the surrounding CNC silver housing.
    holdout_mat = bpy.data.materials.new("CloseUpGlassHoldout")
    holdout_mat.use_nodes = True
    nt = holdout_mat.node_tree
    nt.nodes.clear()
    out_node = nt.nodes.new("ShaderNodeOutputMaterial")
    hold_node = nt.nodes.new("ShaderNodeHoldout")
    nt.links.new(hold_node.outputs["Holdout"], out_node.inputs["Surface"])

    glass_obj.data.materials.clear()
    glass_obj.data.materials.append(holdout_mat)
    # Slightly recess the Holdout plate downward (-0.45mm) so all 4 matte-black
    # hex bolts + inner hex recesses sit completely proud on top of alpha=0.
    glass_obj.location.z -= 0.45

    pixel_col = bpy.data.collections["03   /   Pixel • 6 × 6"]
    bolt_names = {
        o.name
        for o in pixel_col.objects
        if o.type == "MESH" and (o.name.startswith("Socket") or o.name.startswith("Bolt"))
    }
    visible_set = {"CNC Unibody", glass_obj.name} | bolt_names
    set_render_visibility(visible_set)

    base_energies = {
        o.name: o.data.energy for o in bpy.data.objects if o.type == "LIGHT"
    }

    for mode in ("dark", "light"):
        configure_lighting(base_energies, mode)
        if mode == "dark":
            rim = bpy.data.objects.get("Rim")
            if rim and rim.type == "LIGHT":
                rim.data.energy = base_energies.get("Rim", rim.data.energy) * 0.95
        render_to(scene, os.path.join(out_dir, f"closeup-bezel-{mode}.png"))

    return glass_rect, cavity_rect


BADGE_RES_X = 512
BADGE_FULL_RES_Y = 192
BADGE_RES_Y = 84


def export_yogo75_badge(out_dir):
    """Render a crisp pure-white-on-transparent PNG containing ONLY the bottom-right
    V3 'YOGO 75' wordmark, cropped to the exact top 84 rows of the original 512×192
    full-badge orthographic camera so relative placement stays identical to Build 8.
    Read-only with respect to the source .blend file.
    """
    bpy.ops.wm.open_mainfile(filepath=SOURCE_BLEND)
    scene = bpy.context.scene
    setup_cycles(scene, samples=32)
    scene.render.resolution_x = BADGE_RES_X
    scene.render.resolution_y = BADGE_RES_Y
    scene.render.use_border = False
    scene.render.use_crop_to_border = False
    scene.render.film_transparent = True
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"
    scene.view_settings.exposure = 0.0

    badge_names = ["YOGO 75", "Line 1", "Line 2"]
    badge_objs = [bpy.data.objects[name] for name in badge_names if name in bpy.data.objects]
    if len(badge_objs) != len(badge_names):
        missing = [name for name in badge_names if name not in bpy.data.objects]
        raise RuntimeError(f"Missing badge objects in blend: {missing}")

    # Compute the original full-badge union bbox BEFORE stripping the '75%' splines
    # so cx, ortho_scale, and y_top match the Build 8 framing exactly.
    boxes = [world_bbox(o) for o in badge_objs]
    min_x = min(b[0] for b in boxes)
    max_x = max(b[1] for b in boxes)
    min_y = min(b[2] for b in boxes)
    max_y = max(b[3] for b in boxes)
    cx = (min_x + max_x) * 0.5
    cy_full = (min_y + max_y) * 0.5
    span_x = max_x - min_x
    span_y = max_y - min_y
    ortho_scale = max(span_x + 0.36, (span_y + 0.21) * (BADGE_RES_X / BADGE_FULL_RES_Y))

    full_span_y = ortho_scale * (BADGE_FULL_RES_Y / BADGE_RES_X)
    crop_span_y = ortho_scale * (BADGE_RES_Y / BADGE_RES_X)
    y_top = cy_full + full_span_y * 0.5
    cy_crop = y_top - crop_span_y * 0.5

    cam_data = bpy.data.cameras.new("BadgeOrthoCam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = ortho_scale
    cam_data.clip_start = 1.0
    cam_data.clip_end = 1000.0
    cam_obj = bpy.data.objects.new("BadgeOrthoCam", cam_data)
    cam_obj.location = (cx, cy_crop, 400.0)
    cam_obj.rotation_euler = (0.0, 0.0, 0.0)
    scene.collection.objects.link(cam_obj)
    scene.camera = cam_obj

    # Remove only the lower '75%' splines from the in-memory 'YOGO 75' curve (never save .blend).
    yogo_obj = bpy.data.objects["YOGO 75"]
    mw = yogo_obj.matrix_world
    splines_to_remove = []
    for sp in yogo_obj.data.splines:
        pts = [mw @ mathutils.Vector(p.co[:3]) for p in (sp.bezier_points if sp.type == "BEZIER" else sp.points)]
        if max(p.y for p in pts) < -53.0:
            splines_to_remove.append(sp)
    for sp in splines_to_remove:
        yogo_obj.data.splines.remove(sp)

    white_mat = bpy.data.materials.new("Yogo75BadgePureWhite")
    white_mat.use_nodes = True
    nt = white_mat.node_tree
    nt.nodes.clear()
    out_node = nt.nodes.new("ShaderNodeOutputMaterial")
    emit_node = nt.nodes.new("ShaderNodeEmission")
    emit_node.inputs["Color"].default_value = (1.0, 1.0, 1.0, 1.0)
    emit_node.inputs["Strength"].default_value = 1.0
    nt.links.new(emit_node.outputs["Emission"], out_node.inputs["Surface"])

    yogo_obj.data.materials.clear()
    yogo_obj.data.materials.append(white_mat)

    set_render_visibility({"YOGO 75"})
    out_path = os.path.join(out_dir, "yogo75-badge.png")
    render_to(scene, out_path)
    print(f"BADGE_FULL_BBOX_X={min_x:.3f}..{max_x:.3f} Y={min_y:.3f}..{max_y:.3f} ORTHO={ortho_scale:.3f} REMOVED_SPLINES={len(splines_to_remove)} CY_CROP={cy_crop:.3f}")


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    manifest_path = os.path.join(OUT_DIR, "layout-manifest.json")

    if "--badge-only" in sys.argv:
        export_yogo75_badge(OUT_DIR)
        print("BADGE_ONLY_EXPORTED")
        return

    if "--closeup-only" in sys.argv:
        glass_rect, cavity_rect = export_closeup_bezel(OUT_DIR)
        if os.path.exists(manifest_path):
            with open(manifest_path, "r", encoding="utf-8") as f:
                manifest = json.load(f)
            manifest["closeUpGlassRect"] = glass_rect
            manifest["closeUpCavityRect"] = cavity_rect
            with open(manifest_path, "w", encoding="utf-8") as f:
                json.dump(manifest, f, indent=2)
            print(f"UPDATED_MANIFEST: {manifest_path}")
        print("CLOSEUP_ONLY_EXPORTED")
        return

    bpy.ops.wm.open_mainfile(filepath=SOURCE_BLEND)
    scene = bpy.context.scene
    setup_cycles(scene, samples=48)
    create_ortho_camera(scene)

    manifest, groups, borders = collect_manifest_and_groups()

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

    # Fixed orthographic close-up CNC bezel + 4 bolts PNGs (dark & light)
    glass_rect, cavity_rect = export_closeup_bezel(OUT_DIR)
    export_yogo75_badge(OUT_DIR)
    manifest["closeUpGlassRect"] = glass_rect
    manifest["closeUpCavityRect"] = cavity_rect
    with open(manifest_path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2)
    print(f"WROTE_MANIFEST: {manifest_path}")
    print("ALL_ASSETS_EXPORTED")


if __name__ == "__main__":
    main()
