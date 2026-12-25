module geom_2d_pipe_struct_mod
  use iso_c_binding
  use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
  use geom_preprocess_htab_subgrid_engine
  implicit none
  private
  type :: bridge_reach
    logical :: standard_pressure=.false.
    real(8) :: us=0.d0, ds=0.d0, contraction=0.d0, expansion=0.d0
    real(8) :: lb(2)=0.d0,rb(2)=0.d0
    integer :: count(2)=0
    real(8) :: left(16,2)=0.d0,right(16,2)=0.d0,trigger(16,2)=0.d0
    logical :: permanent(16,2)=.false.
  end type
  public :: run_2d_subgrid_preprocess, run_pipe_preprocess, run_missing_structure_htabs
  public :: pt_in_poly, pt_in_or_on_poly, decimate_curve_2col, eval_pipe_section
  public :: approach_head, box_flow, eval_struct_q, calc_pier_blockage, integrate_br_opening, eval_xs_geom, eval_weir_seg
  public :: interp_1d_f, interp_1d_d, find_bracket_xs, fill_prof_mann, find_name_idx
  public :: sort_unique_f64_fast, build_cell_ve_fast, build_face_table_fast, fill_poly_in_grid

  interface
    function gp_h5_path_exists(fid, path) bind(C, name='gp_h5_path_exists')
      import :: c_int64_t, c_char, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t) :: gp_h5_path_exists
    end function gp_h5_path_exists

    function gp_h5_ensure_group(fid, path) bind(C, name='gp_h5_ensure_group')
      import :: c_int64_t, c_char, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t) :: gp_h5_ensure_group
    end function gp_h5_ensure_group

    function gp_h5_dset_dims(fid, path, d0, d1) bind(C, name='gp_h5_dset_dims')
      import :: c_int64_t, c_char, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t), intent(out) :: d0, d1
      integer(c_int32_t) :: gp_h5_dset_dims
    end function gp_h5_dset_dims

    function gp_h5_read_i32(fid, path, out_arr) bind(C, name='gp_h5_read_i32')
      import :: c_int64_t, c_char, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t), intent(out) :: out_arr(*)
      integer(c_int32_t) :: gp_h5_read_i32
    end function gp_h5_read_i32

    function gp_h5_read_f32(fid, path, out_arr) bind(C, name='gp_h5_read_f32')
      import :: c_int64_t, c_char, c_float, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      real(c_float), intent(out) :: out_arr(*)
      integer(c_int32_t) :: gp_h5_read_f32
    end function gp_h5_read_f32

    function gp_h5_read_f64(fid, path, out_arr) bind(C, name='gp_h5_read_f64')
      import :: c_int64_t, c_char, c_double, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      real(c_double), intent(out) :: out_arr(*)
      integer(c_int32_t) :: gp_h5_read_f64
    end function gp_h5_read_f64

    function gp_h5_write_i32_2d(fid, path, n0, n1, data) bind(C, name='gp_h5_write_i32_2d')
      import :: c_int64_t, c_char, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t), value :: n0, n1
      integer(c_int32_t), intent(in) :: data(*)
      integer(c_int32_t) :: gp_h5_write_i32_2d
    end function gp_h5_write_i32_2d

    function gp_h5_write_f32_1d(fid, path, n, data) bind(C, name='gp_h5_write_f32_1d')
      import :: c_int64_t, c_char, c_int32_t, c_float
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t), value :: n
      real(c_float), intent(in) :: data(*)
      integer(c_int32_t) :: gp_h5_write_f32_1d
    end function gp_h5_write_f32_1d

    function gp_h5_write_f32_2d(fid, path, n0, n1, data) bind(C, name='gp_h5_write_f32_2d')
      import :: c_int64_t, c_char, c_int32_t, c_float
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: path(*)
      integer(c_int32_t), value :: n0, n1
      real(c_float), intent(in) :: data(*)
      integer(c_int32_t) :: gp_h5_write_f32_2d
    end function gp_h5_write_f32_2d

    function gp_h5_set_attr_i32(fid, obj_path, attr_name, val) bind(C, name='gp_h5_set_attr_i32')
      import :: c_int64_t, c_char, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: obj_path(*), attr_name(*)
      integer(c_int32_t), value :: val
      integer(c_int32_t) :: gp_h5_set_attr_i32
    end function gp_h5_set_attr_i32

    function gp_h5_set_attr_str_scalar(fid, obj_path, attr_name, val) bind(C, name='gp_h5_set_attr_str_scalar')
      import :: c_int64_t, c_char, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: obj_path(*), attr_name(*), val(*)
      integer(c_int32_t) :: gp_h5_set_attr_str_scalar
    end function gp_h5_set_attr_str_scalar

    function gp_h5_set_attr_str_1d(fid, obj_path, attr_name, n, str_len, flat_vals) bind(C, name='gp_h5_set_attr_str_1d')
      import :: c_int64_t, c_char, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: obj_path(*), attr_name(*), flat_vals(*)
      integer(c_int32_t), value :: n, str_len
      integer(c_int32_t) :: gp_h5_set_attr_str_1d
    end function gp_h5_set_attr_str_1d

    function gp_h5_set_attr_timestamp(fid, obj_path, attr_name) bind(C, name='gp_h5_set_attr_timestamp')
      import :: c_int64_t, c_char, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: obj_path(*), attr_name(*)
      integer(c_int32_t) :: gp_h5_set_attr_timestamp
    end function gp_h5_set_attr_timestamp

    function gp_h5_list_subgroups(fid, grp_path, max_items, str_len, flat_names, n_out) &
        bind(C, name='gp_h5_list_subgroups')
      import :: c_int64_t, c_char, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: grp_path(*)
      integer(c_int32_t), value :: max_items, str_len
      character(kind=c_char), intent(out) :: flat_names(*)
      integer(c_int32_t), intent(out) :: n_out
      integer(c_int32_t) :: gp_h5_list_subgroups
    end function gp_h5_list_subgroups

    function gp_h5_get_attr_str(fid, obj_path, attr_name, str_len, out_str) bind(C, name='gp_h5_get_attr_str')
      import :: c_int64_t, c_char, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: obj_path(*), attr_name(*)
      integer(c_int32_t), value :: str_len
      character(kind=c_char), intent(out) :: out_str(*)
      integer(c_int32_t) :: gp_h5_get_attr_str
    end function gp_h5_get_attr_str

    function gp_h5_read_2d_attrs(fid, max_areas, n_out, names64, mann, vol_tol, face_tol, &
        face_area_tol, face_conv_ratio, spacing_dx, spacing_dy) bind(C, name='gp_h5_read_2d_attrs')
      import :: c_int64_t, c_int32_t, c_char, c_float
      integer(c_int64_t), value :: fid
      integer(c_int32_t), value :: max_areas
      integer(c_int32_t), intent(out) :: n_out
      character(kind=c_char), intent(out) :: names64(*)
      real(c_float), intent(out) :: mann(*), vol_tol(*), face_tol(*), face_area_tol(*), &
                                    face_conv_ratio(*), spacing_dx(*), spacing_dy(*)
      integer(c_int32_t) :: gp_h5_read_2d_attrs
    end function gp_h5_read_2d_attrs

    function gp_h5_read_pipe_conduits(fid, max_c, n_out, name32, sys32, shape16, &
        length, rise, span, mann, us_elev, ds_elev, slope) bind(C, name='gp_h5_read_pipe_conduits')
      import :: c_int64_t, c_int32_t, c_char, c_double, c_float
      integer(c_int64_t), value :: fid
      integer(c_int32_t), value :: max_c
      integer(c_int32_t), intent(out) :: n_out
      character(kind=c_char), intent(out) :: name32(*), sys32(*), shape16(*)
      real(c_double), intent(out) :: length(*)
      real(c_float), intent(out) :: rise(*), span(*), mann(*), us_elev(*), ds_elev(*), slope(*)
      integer(c_int32_t) :: gp_h5_read_pipe_conduits
    end function gp_h5_read_pipe_conduits

    function gp_h5_read_pipe_nodes(fid, max_n, n_out, name32, sys32, inv_elev, base_area, terr_elev, depth) &
        bind(C, name='gp_h5_read_pipe_nodes')
      import :: c_int64_t, c_int32_t, c_char, c_float
      integer(c_int64_t), value :: fid
      integer(c_int32_t), value :: max_n
      integer(c_int32_t), intent(out) :: n_out
      character(kind=c_char), intent(out) :: name32(*), sys32(*)
      real(c_float), intent(out) :: inv_elev(*), base_area(*), terr_elev(*), depth(*)
      integer(c_int32_t) :: gp_h5_read_pipe_nodes
    end function gp_h5_read_pipe_nodes

    function gp_h5_read_pipe_faces_meta(fid, dset_path, n_faces, cond_id, cond_sta, cell_us, cell_ds, elev) &
        bind(C, name='gp_h5_read_pipe_faces_meta')
      import :: c_int64_t, c_char, c_int32_t, c_float
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: dset_path(*)
      integer(c_int32_t), value :: n_faces
      integer(c_int32_t), intent(out) :: cond_id(*), cell_us(*), cell_ds(*)
      real(c_float), intent(out) :: cond_sta(*), elev(*)
      integer(c_int32_t) :: gp_h5_read_pipe_faces_meta
    end function gp_h5_read_pipe_faces_meta

    function gp_h5_write_pipe_face_shape_pts(fid, dset_path, n, info_idx) &
        bind(C, name='gp_h5_write_pipe_face_shape_pts')
      import :: c_int64_t, c_char, c_int32_t
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: dset_path(*)
      integer(c_int32_t), value :: n
      integer(c_int32_t), intent(in) :: info_idx(*)
      integer(c_int32_t) :: gp_h5_write_pipe_face_shape_pts
    end function gp_h5_write_pipe_face_shape_pts

    function gp_h5_write_pipe_face_prop_tbl(fid, dset_path, n, nx, ny, elev, info_idx, cond_idx) &
        bind(C, name='gp_h5_write_pipe_face_prop_tbl')
      import :: c_int64_t, c_char, c_int32_t, c_float
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: dset_path(*)
      integer(c_int32_t), value :: n
      real(c_float), intent(in) :: nx(*), ny(*), elev(*)
      integer(c_int32_t), intent(in) :: info_idx(*), cond_idx(*)
      integer(c_int32_t) :: gp_h5_write_pipe_face_prop_tbl
    end function gp_h5_write_pipe_face_prop_tbl

    function gp_h5_write_pipe_cell_prop_tbl(fid, dset_path, n, us_elev, ds_elev, min_elev, area, info_idx) &
        bind(C, name='gp_h5_write_pipe_cell_prop_tbl')
      import :: c_int64_t, c_char, c_int32_t, c_float
      integer(c_int64_t), value :: fid
      character(kind=c_char), intent(in) :: dset_path(*)
      integer(c_int32_t), value :: n
      real(c_float), intent(in) :: us_elev(*), ds_elev(*), min_elev(*), area(*)
      integer(c_int32_t), intent(in) :: info_idx(*)
      integer(c_int32_t) :: gp_h5_write_pipe_cell_prop_tbl
    end function gp_h5_write_pipe_cell_prop_tbl

    function gp_h5_read_struct_full(fid, max_st, n_out, snn_id, st_type16, grp64, &
        river16, reach16, rs8, us_dist, weir_width, weir_max_subm, weir_min_el, weir_coef, &
        culv_grps, gate_grps, htab_ff_pts, htab_rc_cnt, htab_rc_pts, &
        htab_hw_max, htab_tw_max, htab_max_flow, br_contr, br_expan, use_override_htab, pressure_eg, &
        us_lb, us_rb, ds_lb, ds_rb, us_ineff_ls, us_ineff_le, us_ineff_rs, us_ineff_re, &
        ds_ineff_ls, ds_ineff_le, ds_ineff_rs, ds_ineff_re) bind(C, name='gp_h5_read_struct_full')
      import :: c_int64_t, c_int32_t, c_char, c_float
      integer(c_int64_t), value :: fid
      integer(c_int32_t), value :: max_st
      integer(c_int32_t), intent(out) :: n_out, snn_id(*), culv_grps(*), gate_grps(*), &
        htab_ff_pts(*), htab_rc_cnt(*), htab_rc_pts(*), use_override_htab(*), pressure_eg(*)
      character(kind=c_char), intent(out) :: st_type16(*), grp64(*), river16(*), reach16(*), rs8(*)
      real(c_float), intent(out) :: us_dist(*), weir_width(*), weir_max_subm(*), weir_min_el(*), &
        weir_coef(*), htab_hw_max(*), htab_tw_max(*), htab_max_flow(*), br_contr(*), br_expan(*), &
        us_lb(*), us_rb(*), ds_lb(*), ds_rb(*), us_ineff_ls(*), us_ineff_le(*), us_ineff_rs(*), &
        us_ineff_re(*), ds_ineff_ls(*), ds_ineff_le(*), ds_ineff_rs(*), ds_ineff_re(*)
      integer(c_int32_t) :: gp_h5_read_struct_full
    end function gp_h5_read_struct_full

    function gp_h5_read_struct_table_info(fid, max_st, n_out, us_xs_idx, us_xs_cnt, &
        us_br_idx, us_br_cnt, us_weir_idx, us_weir_cnt, us_lid_idx, us_lid_cnt, &
        ds_xs_idx, ds_xs_cnt, ds_br_idx, ds_br_cnt, ds_weir_idx, ds_weir_cnt, &
        ds_lid_idx, ds_lid_cnt, us_mann_idx, us_mann_cnt, ds_mann_idx, ds_mann_cnt) &
        bind(C, name='gp_h5_read_struct_table_info')
      import :: c_int64_t, c_int32_t
      integer(c_int64_t), value :: fid
      integer(c_int32_t), value :: max_st
      integer(c_int32_t), intent(out) :: n_out, us_xs_idx(*), us_xs_cnt(*), us_br_idx(*), us_br_cnt(*), &
        us_weir_idx(*), us_weir_cnt(*), us_lid_idx(*), us_lid_cnt(*), ds_xs_idx(*), ds_xs_cnt(*), &
        ds_br_idx(*), ds_br_cnt(*), ds_weir_idx(*), ds_weir_cnt(*), ds_lid_idx(*), ds_lid_cnt(*), &
        us_mann_idx(*), us_mann_cnt(*), ds_mann_idx(*), ds_mann_cnt(*)
      integer(c_int32_t) :: gp_h5_read_struct_table_info
    end function gp_h5_read_struct_table_info

    function gp_h5_read_struct_bridge_coef(fid, max_b, n_out, struct_id, low_ss, use_mom, mom_cd, &
        use_yarn, yarn_k, high_ss, subm_in_cd, subm_io_cd, low_cord_weir) &
        bind(C, name='gp_h5_read_struct_bridge_coef')
      import :: c_int64_t, c_int32_t, c_float
      integer(c_int64_t), value :: fid
      integer(c_int32_t), value :: max_b
      integer(c_int32_t), intent(out) :: n_out, struct_id(*), low_ss(*), use_mom(*), use_yarn(*), high_ss(*)
      real(c_float), intent(out) :: mom_cd(*), yarn_k(*), subm_in_cd(*), subm_io_cd(*), low_cord_weir(*)
      integer(c_int32_t) :: gp_h5_read_struct_bridge_coef
    end function gp_h5_read_struct_bridge_coef

    function gp_h5_read_struct_piers(fid, max_p, n_out, struct_id, us_sta, ds_sta, us_prof_idx, us_prof_cnt) &
        bind(C, name='gp_h5_read_struct_piers')
      import :: c_int64_t, c_int32_t, c_float
      integer(c_int64_t), value :: fid
      integer(c_int32_t), value :: max_p
      integer(c_int32_t), intent(out) :: n_out, struct_id(*), us_prof_idx(*), us_prof_cnt(*)
      real(c_float), intent(out) :: us_sta(*), ds_sta(*)
      integer(c_int32_t) :: gp_h5_read_struct_piers
    end function gp_h5_read_struct_piers

    function gp_h5_read_struct_culverts(fid, max_c, n_out, struct_id, shape, rise, span, length, &
        mann_top, mann_bot, ent_loss, exit_loss, us_inv, ds_inv, barrels, chart, scale) &
        bind(C, name='gp_h5_read_struct_culverts')
      import :: c_int64_t, c_int32_t, c_float
      integer(c_int64_t), value :: fid
      integer(c_int32_t), value :: max_c
      integer(c_int32_t), intent(out) :: n_out, struct_id(*), shape(*), barrels(*), chart(*), scale(*)
      real(c_float), intent(out) :: rise(*), span(*), length(*), mann_top(*), mann_bot(*), &
        ent_loss(*), exit_loss(*), us_inv(*), ds_inv(*)
      integer(c_int32_t) :: gp_h5_read_struct_culverts
    end function gp_h5_read_struct_culverts

    function gp_h5_read_struct_gates(fid, max_g, n_out, struct_id, width, height, invert, method, &
        sluice_c, radial_c, orifice_c, weir_c, openings) bind(C, name='gp_h5_read_struct_gates')
      import :: c_int64_t, c_int32_t, c_float
      integer(c_int64_t), value :: fid
      integer(c_int32_t), value :: max_g
      integer(c_int32_t), intent(out) :: n_out, struct_id(*), method(*), openings(*)
      real(c_float), intent(out) :: width(*), height(*), invert(*), sluice_c(*), radial_c(*), &
        orifice_c(*), weir_c(*)
      integer(c_int32_t) :: gp_h5_read_struct_gates
    end function gp_h5_read_struct_gates

    function gp_dem_open(hdf_path, terrain_hint, out_nodata) bind(C, name='gp_dem_open')
      import :: c_char, c_double, c_int32_t
      character(kind=c_char), intent(in) :: hdf_path(*), terrain_hint(*)
      real(c_double), intent(out) :: out_nodata
      integer(c_int32_t) :: gp_dem_open
    end function gp_dem_open

    function gp_dem_sample_z(handle, x, y, z_out) bind(C, name='gp_dem_sample_z')
      import :: c_int32_t, c_double
      integer(c_int32_t), value :: handle
      real(c_double), value :: x, y
      real(c_double), intent(out) :: z_out
      integer(c_int32_t) :: gp_dem_sample_z
    end function gp_dem_sample_z

    function gp_dem_sample_grid(handle, nx, ny, ld, xg, yg, in_mask, zgrid, ok_mask) &
        bind(C, name='gp_dem_sample_grid')
      import :: c_int32_t, c_double
      integer(c_int32_t), value :: handle, nx, ny, ld
      real(c_double), intent(in) :: xg(*), yg(*)
      integer(c_int32_t), intent(in) :: in_mask(*)
      real(c_double), intent(out) :: zgrid(*)
      integer(c_int32_t), intent(out) :: ok_mask(*)
      integer(c_int32_t) :: gp_dem_sample_grid
    end function gp_dem_sample_grid

    subroutine gp_dem_get_pixel_size(handle, dx_out, dy_out) bind(C, name='gp_dem_get_pixel_size')
      import :: c_int32_t, c_double
      integer(c_int32_t), value :: handle
      real(c_double), intent(out) :: dx_out, dy_out
    end subroutine gp_dem_get_pixel_size

    subroutine gp_dem_prefetch_bbox(handle, xmin, xmax, ymin, ymax) bind(C, name='gp_dem_prefetch_bbox')
      import :: c_int32_t, c_double
      integer(c_int32_t), value :: handle
      real(c_double), value :: xmin, xmax, ymin, ymax
    end subroutine gp_dem_prefetch_bbox

    subroutine gp_dem_close(handle) bind(C, name='gp_dem_close')
      import :: c_int32_t
      integer(c_int32_t), value :: handle
    end subroutine gp_dem_close
  end interface

contains

  pure function cstr_f(s) result(res)
    character(len=*), intent(in) :: s
    character(len=len_trim(s)+1, kind=c_char) :: res
    res = trim(s) // c_null_char
  end function cstr_f

  subroutine pack_str_1d(arr, n, slen, flat)
    character(len=*), intent(in) :: arr(n)
    integer(c_int32_t), intent(in) :: n, slen
    character(len=1, kind=c_char), intent(out) :: flat(n * slen)
    integer :: i, j, L
    flat = ' '
    do i = 1, n
      L = min(len_trim(arr(i)), slen)
      do j = 1, L
        flat((i - 1) * slen + j) = arr(i)(j:j)
      end do
    end do
  end subroutine pack_str_1d

  !> Ray-casting point-in-polygon test (strict interior) for an n-vertex polygon.
  pure logical function pt_in_poly(x, y, px, py, n)
    real(8), intent(in) :: x, y, px(n), py(n)
    integer, intent(in) :: n
    integer :: i, j
    pt_in_poly = .false.
    if (n < 3) return
    j = n
    do i = 1, n
      if (((py(i) > y) .neqv. (py(j) > y)) .and. &
          (x < (px(j) - px(i)) * (y - py(i)) / (py(j) - py(i) + 1.0d-30) + px(i))) then
        pt_in_poly = .not. pt_in_poly
      end if
      j = i
    end do
  end function pt_in_poly

  !> Point-in-polygon test inclusive of boundary edges and vertices.
  pure logical function pt_in_or_on_poly(x, y, px, py, n)
    real(8), intent(in) :: x, y, px(n), py(n)
    integer, intent(in) :: n
    integer :: i, j
    real(8) :: ax, ay, bx, by, dx, dy, len2, t, cx, cy
    pt_in_or_on_poly = pt_in_poly(x, y, px, py, n)
    if (pt_in_or_on_poly .or. n < 3) return
    j = n
    do i = 1, n
      ax = px(j); ay = py(j); bx = px(i); by = py(i)
      dx = bx - ax; dy = by - ay
      len2 = dx * dx + dy * dy
      if (len2 > 1.0d-20) then
        t = ((x - ax) * dx + (y - ay) * dy) / len2
        if (t < 0.0d0) t = 0.0d0
        if (t > 1.0d0) t = 1.0d0
        cx = ax + t * dx; cy = ay + t * dy
        if ((x - cx) * (x - cx) + (y - cy) * (y - cy) <= 1.0d-8) then
          pt_in_or_on_poly = .true.
          return
        end if
      end if
      j = i
    end do
  end function pt_in_or_on_poly

  !> Iterative quicksort + deduplication (O(N log N), zero recursion stack risk).
  subroutine sort_unique_f64_fast(n, vals, tol)
    integer, intent(inout) :: n
    real(8), intent(inout) :: vals(:)
    real(8), intent(in) :: tol
    integer :: lo_stk(64), hi_stk(64), top, lo, hi, i, j, k, mid
    real(8) :: piv, tmp

    if (n <= 1) return
    top = 1
    lo_stk(1) = 1
    hi_stk(1) = n
    do while (top > 0)
      lo = lo_stk(top)
      hi = hi_stk(top)
      top = top - 1
      do while (hi - lo > 20)
        mid = (lo + hi) / 2
        if (vals(mid) < vals(lo)) then; tmp = vals(lo); vals(lo) = vals(mid); vals(mid) = tmp; end if
        if (vals(hi) < vals(lo))  then; tmp = vals(lo); vals(lo) = vals(hi);  vals(hi)  = tmp; end if
        if (vals(hi) < vals(mid)) then; tmp = vals(mid); vals(mid) = vals(hi); vals(hi) = tmp; end if
        piv = vals(mid)
        i = lo - 1
        j = hi + 1
        do
          do
            i = i + 1
            if (vals(i) >= piv) exit
          end do
          do
            j = j - 1
            if (vals(j) <= piv) exit
          end do
          if (i >= j) exit
          tmp = vals(i); vals(i) = vals(j); vals(j) = tmp
        end do
        if (j - lo < hi - (j + 1)) then
          if (j + 1 < hi .and. top < 64) then
            top = top + 1; lo_stk(top) = j + 1; hi_stk(top) = hi
          end if
          hi = j
        else
          if (lo < j .and. top < 64) then
            top = top + 1; lo_stk(top) = lo; hi_stk(top) = j
          end if
          lo = j + 1
        end if
      end do
      do i = lo + 1, hi
        tmp = vals(i)
        j = i - 1
        do while (j >= lo)
          if (vals(j) <= tmp) exit
          vals(j + 1) = vals(j)
          j = j - 1
        end do
        vals(j + 1) = tmp
      end do
    end do

    k = 1
    do i = 2, n
      if (abs(vals(i) - vals(k)) > tol) then
        k = k + 1
        vals(k) = vals(i)
      end if
    end do
    n = k
  end subroutine sort_unique_f64_fast

  !> First index k in 1..n such that arr(k) > val (returns n+1 if none).
  pure integer function upper_bound_f64(arr, n, val) result(lo)
    real(8), intent(in) :: arr(*)
    integer, intent(in) :: n
    real(8), intent(in) :: val
    integer :: hi, mid
    lo = 1
    hi = n + 1
    do while (lo < hi)
      mid = (lo + hi) / 2
      if (arr(mid) <= val) then
        lo = mid + 1
      else
        hi = mid
      end if
    end do
  end function upper_bound_f64

  !> First index k in 1..n such that arr(k) >= val (returns n+1 if none).
  pure integer function lower_bound_f64(arr, n, val) result(lo)
    real(8), intent(in) :: arr(*)
    integer, intent(in) :: n
    real(8), intent(in) :: val
    integer :: hi, mid
    lo = 1
    hi = n + 1
    do while (lo < hi)
      mid = (lo + hi) / 2
      if (arr(mid) < val) then
        lo = mid + 1
      else
        hi = mid
      end if
    end do
  end function lower_bound_f64

  !> Hoisted scanline + axis-aligned rectangle fast path for filling in_grid(nx_g, ny_g).
  !> Matches pt_in_or_on_poly(xgrid(ix), ygrid(iy), poly_x, poly_y, nv) identically.
  subroutine fill_poly_in_grid(nx_g, ny_g, xgrid, ygrid, poly_x, poly_y, nv, &
                               xmin, xmax, ymin, ymax, parea, in_grid)
    integer, intent(in) :: nx_g, ny_g, nv
    real(8), intent(in) :: xgrid(nx_g), ygrid(ny_g), poly_x(nv), poly_y(nv)
    real(8), intent(in) :: xmin, xmax, ymin, ymax, parea
    logical, intent(out) :: in_grid(nx_g, ny_g)

    real(8) :: ax(32), ay(32), edx(32), edy(32), einv_len2(32), eslope(32)
    real(8) :: eymin(32), eymax(32), exmin(32), exmax(32), xcross(32)
    integer :: act_e(32), ncross, nact, i, j, ix, iy, k, ei, n_e
    real(8) :: y, x, t, cx, cy, bbox_area
    logical :: inside

    if (nv < 3) then
      in_grid = .false.
      return
    end if

    ! Fast path for axis-aligned rectangular cells (dominant in structured 2D meshes)
    bbox_area = (xmax - xmin) * (ymax - ymin)
    if (nv == 4 .and. bbox_area > 0.0d0 .and. abs(parea - bbox_area) <= 1.0d-6 * bbox_area) then
      do iy = 1, ny_g
        inside = (ygrid(iy) >= ymin - 1.0d-4 .and. ygrid(iy) <= ymax + 1.0d-4)
        do ix = 1, nx_g
          in_grid(ix, iy) = inside .and. (xgrid(ix) >= xmin - 1.0d-4 .and. xgrid(ix) <= xmax + 1.0d-4)
        end do
      end do
      return
    end if

    n_e = min(nv, 32)
    j = n_e
    do i = 1, n_e
      ax(i) = poly_x(j)
      ay(i) = poly_y(j)
      edx(i) = poly_x(i) - poly_x(j)
      edy(i) = poly_y(i) - poly_y(j)
      t = edx(i) * edx(i) + edy(i) * edy(i)
      if (t > 1.0d-20) then
        einv_len2(i) = 1.0d0 / t
      else
        einv_len2(i) = 0.0d0
      end if
      eslope(i) = (poly_x(j) - poly_x(i)) / (poly_y(j) - poly_y(i) + 1.0d-30)
      eymin(i) = min(poly_y(i), poly_y(j)) - 1.1d-4
      eymax(i) = max(poly_y(i), poly_y(j)) + 1.1d-4
      exmin(i) = min(poly_x(i), poly_x(j)) - 1.1d-4
      exmax(i) = max(poly_x(i), poly_x(j)) + 1.1d-4
      j = i
    end do

    do iy = 1, ny_g
      y = ygrid(iy)
      ncross = 0
      nact = 0
      j = n_e
      do i = 1, n_e
        if ((poly_y(i) > y) .neqv. (poly_y(j) > y)) then
          ncross = ncross + 1
          xcross(ncross) = eslope(i) * (y - poly_y(i)) + poly_x(i)
        end if
        if (einv_len2(i) > 0.0d0 .and. y >= eymin(i) .and. y <= eymax(i)) then
          nact = nact + 1
          act_e(nact) = i
        end if
        j = i
      end do

      do ix = 1, nx_g
        x = xgrid(ix)
        inside = .false.
        do k = 1, ncross
          if (x < xcross(k)) inside = .not. inside
        end do
        if (.not. inside) then
          do k = 1, nact
            ei = act_e(k)
            if (x < exmin(ei) .or. x > exmax(ei)) cycle
            t = ((x - ax(ei)) * edx(ei) + (y - ay(ei)) * edy(ei)) * einv_len2(ei)
            if (t < 0.0d0) t = 0.0d0
            if (t > 1.0d0) t = 1.0d0
            cx = ax(ei) + t * edx(ei)
            cy = ay(ei) + t * edy(ei)
            if ((x - cx) * (x - cx) + (y - cy) * (y - cy) <= 1.0d-8) then
              inside = .true.
              exit
            end if
          end do
        end if
        in_grid(ix, iy) = inside
      end do
    end do
  end subroutine fill_poly_in_grid

  !> Exact zero-allocation face A(z), P(z) table builder matching eval_subgrid_face_exact
  !> bit-for-bit on quadratic tie-breakers while eliminating O(N^2) sort & heap churn.
  subroutine build_face_table_fast(n_samp, s_pts, z_pts, fz_min, dz_step, nz_fine, &
                                   z_tab, af_tab, pf_tab, nz_out)
    integer, intent(in) :: n_samp, nz_fine
    real(8), intent(in) :: s_pts(n_samp), z_pts(n_samp), fz_min, dz_step
    real(8), intent(out) :: z_tab(:), af_tab(:), pf_tab(:)
    integer, intent(out) :: nz_out

    real(8) :: seg_dx(512), seg_ds(512), seg_ylo(512), seg_yhi(512)
    real(8) :: s1, s2, y1, y2, dx, dy, d1, d2, t, xi, dx_w, dy_w, wse, a_acc, p_acc
    integer :: k, i, n_seg, nz

    nz = 0
    do k = 1, max(2, nz_fine)
      nz = nz + 1
      z_tab(nz) = fz_min + dble(k - 1) * dz_step
    end do
    do k = 1, n_samp
      nz = nz + 1
      z_tab(nz) = z_pts(k)
    end do
    call sort_unique_f64_fast(nz, z_tab, 1.0d-12)
    nz_out = nz

    n_seg = max(0, n_samp - 1)
    do i = 1, n_seg
      dx = abs(s_pts(i + 1) - s_pts(i))
      dy = z_pts(i + 1) - z_pts(i)
      seg_dx(i) = dx
      seg_ds(i) = sqrt(dx * dx + dy * dy)
      seg_ylo(i) = min(z_pts(i), z_pts(i + 1))
      seg_yhi(i) = max(z_pts(i), z_pts(i + 1))
    end do

    af_tab(1) = 0.0d0
    pf_tab(1) = 0.0d0
    do k = 2, nz
      wse = z_tab(k)
      a_acc = 0.0d0
      p_acc = 0.0d0
      do i = 1, n_seg
        if (wse <= seg_ylo(i)) cycle
        y1 = z_pts(i); y2 = z_pts(i + 1)
        d1 = wse - y1; d2 = wse - y2
        if (d1 > 0.0d0 .and. d2 > 0.0d0) then
          a_acc = a_acc + 0.5d0 * (d1 + d2) * seg_dx(i)
          p_acc = p_acc + seg_ds(i)
        else if (d1 > 0.0d0) then
          s1 = s_pts(i); s2 = s_pts(i + 1)
          t = d1 / (d1 - d2)
          xi = s1 + t * (s2 - s1)
          dx_w = abs(xi - s1)
          dy_w = wse - y1
          a_acc = a_acc + 0.5d0 * d1 * dx_w
          p_acc = p_acc + sqrt(dx_w * dx_w + dy_w * dy_w)
        else if (d2 > 0.0d0) then
          s1 = s_pts(i); s2 = s_pts(i + 1)
          t = (-d1) / (d2 - d1)
          xi = s1 + t * (s2 - s1)
          dx_w = abs(s2 - xi)
          dy_w = y2 - wse
          a_acc = a_acc + 0.5d0 * d2 * dx_w
          p_acc = p_acc + sqrt(dx_w * dx_w + dy_w * dy_w)
        end if
      end do
      af_tab(k) = a_acc
      pf_tab(k) = p_acc
    end do
  end subroutine build_face_table_fast

  !> Exact O(n_tri log n_z + n_z) difference-array subgrid cell V(z) table builder.
  !> Uses elevation shift (z - z_min) to maintain full 64-bit precision at large elevations.
  subroutine build_cell_ve_fast(n_tri, z1, z2, z3, ta, z_min, dz_step, nz_fine, &
                                z_tab, vol_tab, nz_out, diff_a, diff_az)
    integer, intent(in) :: n_tri, nz_fine
    real(8), intent(in) :: z1(n_tri), z2(n_tri), z3(n_tri), ta(n_tri), z_min, dz_step
    real(8), intent(out) :: z_tab(:), vol_tab(:)
    integer, intent(out) :: nz_out
    real(8), intent(inout) :: diff_a(:), diff_az(:)

    real(8) :: a, b, c, t, ar, zm, inv_k1, inv_k2, dz1, dz3, ca, caz, wse
    integer :: k, i, k1, k3, nz

    nz = 0
    do k = 1, max(2, nz_fine)
      nz = nz + 1
      z_tab(nz) = z_min + dble(k - 1) * dz_step
    end do
    do i = 1, n_tri
      z_tab(nz + 1) = z1(i)
      z_tab(nz + 2) = z2(i)
      z_tab(nz + 3) = z3(i)
      nz = nz + 3
    end do
    call sort_unique_f64_fast(nz, z_tab, 1.0d-12)
    nz_out = nz

    vol_tab(1:nz) = 0.0d0
    diff_a(1:nz+1) = 0.0d0
    diff_az(1:nz+1) = 0.0d0

    do i = 1, n_tri
      ar = ta(i)
      if (ar <= 0.0d0) cycle
      a = z1(i); b = z2(i); c = z3(i)
      if (a > b) then; t = a; a = b; b = t; end if
      if (b > c) then; t = b; b = c; c = t; end if
      if (a > b) then; t = a; a = b; b = t; end if

      k1 = upper_bound_f64(z_tab, nz, a)
      if (k1 > nz) cycle
      zm = (a + b + c) / 3.0d0
      if (c <= a + 1.0d-15) then
        k3 = k1
      else
        k3 = lower_bound_f64(z_tab, nz, c)
        if (k3 < k1) k3 = k1
        if (k1 < k3) then
          inv_k1 = 0.0d0; inv_k2 = 0.0d0
          if (b > a) inv_k1 = ar / (3.0d0 * (b - a) * (c - a))
          if (c > b) inv_k2 = ar / (3.0d0 * (c - b) * (c - a))
          do k = k1, min(k3 - 1, nz)
            wse = z_tab(k)
            if (wse <= b) then
              dz1 = wse - a
              vol_tab(k) = vol_tab(k) + inv_k1 * dz1 * dz1 * dz1
            else
              dz3 = c - wse
              vol_tab(k) = vol_tab(k) + ar * (wse - zm) + inv_k2 * dz3 * dz3 * dz3
            end if
          end do
        end if
      end if
      if (k3 <= nz) then
        diff_a(k3)  = diff_a(k3)  + ar
        diff_az(k3) = diff_az(k3) + ar * (zm - z_min)
      end if
    end do

    ca = 0.0d0; caz = 0.0d0
    do k = 1, nz
      ca  = ca  + diff_a(k)
      caz = caz + diff_az(k)
      vol_tab(k) = vol_tab(k) + ca * (z_tab(k) - z_min) - caz
    end do
  end subroutine build_cell_ve_fast

  ! =========================================================================
  ! 1. 2D Flow Areas subgrid hydraulic property table preprocessing
  ! =========================================================================
  subroutine run_2d_subgrid_preprocess(fid, hdf_path, is_si, force_recompute)
    integer(c_int64_t), intent(in) :: fid
    character(len=*), intent(in) :: hdf_path
    integer, intent(in) :: is_si, force_recompute

    integer(c_int32_t), parameter :: MAX_AREAS = 64
    integer(c_int32_t) :: n_grp, n_attr, rc, dem_h, unit_sys
    character(len=128) :: grp_names(MAX_AREAS)
    character(len=64)  :: attr_names(MAX_AREAS)
    real(c_float) :: a_mann(MAX_AREAS), a_vtol(MAX_AREAS), a_ftol(MAX_AREAS), &
                     a_fatol(MAX_AREAS), a_fcr(MAX_AREAS), a_dx(MAX_AREAS), a_dy(MAX_AREAS)
    integer :: ia, k
    real(8) :: nodata_val, def_mann, def_vtol, def_fatol
    logical :: has_tables
    character(len=512) :: area_path, terr_hint
    character(len=16) :: u_len, u_vol, u_area, u_mann

    if (gp_h5_path_exists(fid, cstr_f('Geometry/2D Flow Areas')) == 0) return

    call list_subgroups_f(fid, 'Geometry/2D Flow Areas', MAX_AREAS, 128, grp_names, n_grp)
    if (n_grp <= 0) return

    n_attr = 0
    a_mann = 0.06_c_float; a_vtol = 0.01_c_float; a_fatol = 0.01_c_float
    if (gp_h5_path_exists(fid, cstr_f('Geometry/2D Flow Areas/Attributes')) /= 0) then
      rc = gp_h5_read_2d_attrs(fid, MAX_AREAS, n_attr, attr_names, a_mann, a_vtol, &
                               a_ftol, a_fatol, a_fcr, a_dx, a_dy)
    end if

    unit_sys = merge(GP_UNIT_SI, GP_UNIT_US, is_si /= 0)
    if (is_si /= 0) then
      u_len = 'm'; u_vol = 'm^3'; u_area = 'm^2'; u_mann = 's/m^(1/3)'
    else
      u_len = 'ft'; u_vol = 'ft^3'; u_area = 'ft^2'; u_mann = 's/m^(1/3)'
    end if

    do ia = 1, n_grp
      area_path = 'Geometry/2D Flow Areas/' // trim(grp_names(ia))
      if (gp_h5_path_exists(fid, cstr_f(trim(area_path) // '/Cells Center Coordinate')) == 0) cycle

      if (force_recompute == 0) then
        has_tables = dset_nonempty(fid, trim(area_path) // '/Cells Volume Elevation Info')
        if (has_tables) has_tables = dset_nonempty(fid, trim(area_path) // '/Cells Volume Elevation Values')
        if (has_tables) has_tables = dset_nonempty(fid, trim(area_path) // '/Faces Area Elevation Info')
        if (has_tables) has_tables = dset_nonempty(fid, trim(area_path) // '/Faces Area Elevation Values')
        if (has_tables) cycle
      end if

      ! Defaults from Attributes
      k = find_name_idx(grp_names(ia), attr_names, n_attr)
      terr_hint = ' '
      rc = gp_h5_get_attr_str(fid, cstr_f(trim(area_path)), cstr_f('Terrain Filename'), 512, terr_hint)
      if (len_trim(terr_hint) == 0) then
        rc = gp_h5_get_attr_str(fid, cstr_f('Geometry/2D Flow Areas'), cstr_f('Terrain Filename'), 512, terr_hint)
      end if
      if (len_trim(terr_hint) == 0) then
        rc = gp_h5_get_attr_str(fid, cstr_f('Geometry'), cstr_f('Terrain Filename'), 512, terr_hint)
      end if
      nodata_val = -9999.0d0
      dem_h = gp_dem_open(cstr_f(trim(hdf_path)), cstr_f(trim(terr_hint)), nodata_val)

      if (k > 0 .and. k <= MAX_AREAS) then
        def_mann  = dble(a_mann(k))
        def_vtol  = dble(a_vtol(k))
        def_fatol = dble(a_fatol(k))
      else
        def_mann  = 0.06d0
        def_vtol  = 0.01d0
        def_fatol = 0.01d0
      end if
      call preprocess_one_2d_area(fid, trim(area_path), dem_h, unit_sys, &
        def_mann, def_vtol, def_fatol, &
        u_len, u_vol, u_area, u_mann)

      if (dem_h > 0) call gp_dem_close(dem_h)
      rc = gp_h5_set_attr_timestamp(fid, cstr_f(trim(area_path)), cstr_f('Property Tables Last Computed'))
    end do
  end subroutine run_2d_subgrid_preprocess

  logical function dset_nonempty(fid, path)
    integer(c_int64_t), intent(in) :: fid
    character(len=*), intent(in) :: path
    integer(c_int32_t) :: d0, d1, rc
    dset_nonempty = .false.
    if (gp_h5_path_exists(fid, cstr_f(trim(path))) == 0) return
    rc = gp_h5_dset_dims(fid, cstr_f(trim(path)), d0, d1)
    if (rc == 0 .and. d0 > 0) dset_nonempty = .true.
  end function dset_nonempty

  subroutine list_subgroups_f(fid, grp_path, max_items, slen, out_names, n_out)
    integer(c_int64_t), intent(in) :: fid
    character(len=*), intent(in) :: grp_path
    integer(c_int32_t), intent(in) :: max_items, slen
    character(len=*), intent(out) :: out_names(max_items)
    integer(c_int32_t), intent(out) :: n_out
    character(len=1, kind=c_char), allocatable :: flat(:)
    integer :: i, j, L, rc
    out_names = ' '
    n_out = 0
    allocate(flat(max_items * slen))
    rc = gp_h5_list_subgroups(fid, cstr_f(trim(grp_path)), max_items, slen, flat, n_out)
    if (rc == 0) then
      do i = 1, n_out
        L = min(len(out_names(i)), slen)
        do j = 1, L
          out_names(i)(j:j) = flat((i - 1) * slen + j)
        end do
      end do
    end if
    deallocate(flat)
  end subroutine list_subgroups_f

  integer function find_name_idx(target, names, n)
    character(len=*), intent(in) :: target
    character(len=*), intent(in) :: names(*)
    integer, intent(in) :: n
    integer :: i
    find_name_idx = 0
    do i = 1, n
      if (trim(adjustl(target)) == trim(adjustl(names(i)))) then
        find_name_idx = i; return
      end if
    end do
  end function find_name_idx

  subroutine preprocess_one_2d_area(fid, area_path, dem_h, unit_sys, area_mann, vol_tol, face_atol, &
                                    u_len, u_vol, u_area, u_mann)
    integer(c_int64_t), intent(in) :: fid
    character(len=*), intent(in) :: area_path, u_len, u_vol, u_area, u_mann
    integer(c_int32_t), intent(in) :: dem_h, unit_sys
    real(8), intent(in) :: area_mann, vol_tol, face_atol

    integer(c_int32_t) :: nc, d1_cc, max_fp, nfp, d1_fp, nf, d1_fc, npv, d1_pv, rc
    real(8), allocatable :: cc(:,:), fp_xy(:,:), pv(:,:), old_cmin(:), old_fmin(:)
    integer(c_int32_t), allocatable :: c_fpi(:,:), f_ci(:,:), f_fpi(:,:), f_pi(:,:)
    real(c_float), allocatable :: c_min_el(:), c_area(:), c_mann(:)
    real(c_float), allocatable :: f_min_el(:), f_lec(:)
    integer(c_int32_t), allocatable :: cv_info(:,:), fa_info(:,:)
    real(c_float), allocatable :: cv_vals(:,:), fa_vals(:,:)
    real(c_float), allocatable :: cv_buf(:,:), fa_buf(:,:)
    integer :: cv_cap, cv_n, fa_cap, fa_n

    integer :: c, f, nv, i, j, ix, iy, nx_g, ny_g, n_tri, n_pts, n_keep, n_samp, p0, pcnt
    integer :: id0, id1, cl, cr, kf, nz_f, nz_c
    real(8) :: dem_dx, dem_dy, z_tmp, poly_x(32), poly_y(32), xmin, xmax, ymin, ymax
    real(8) :: xc, yc, dx_g, dy_g, z_c, parea, tri_a, z_min, z_max, dz_step, tol_v
    real(8) :: z1(3600), z2(3600), z3(3600), ta(3600), zgrid(41, 41), xgrid(41), ygrid(41)
    logical :: in_grid(41, 41), ok_z(41, 41)
    integer(c_int32_t) :: in_mask_c(41, 41), ok_mask_c(41, 41), n_grid_ok
    real(8) :: z_inw, xq, yq, z_q, step_cell, step_face, fz_end0, fz_end1
    integer, allocatable :: cell_nf(:), cell_fidx(:,:)
    real(8), allocatable :: f_totlen(:), f_z0(:), f_z1(:)
    real(8), allocatable :: z_work(:), v_work(:), diff_a(:), diff_az(:)
    logical, allocatable :: f_any_dem(:)
    real(8) :: seg_x(256), seg_y(256), s_pts(512), z_pts(512), tot_len, slen_seg
    real(8) :: z_ftab(600), af_ftab(600), pf_ftab(600)
    real(8) :: fz_min, fz_max, lec_s, da_low, z_cut
    integer :: keep_idx(256), nz_fine
    real(c_float) :: nan_f32, mann_f32
    logical :: any_dem, face_dem
    character(len=1, kind=c_char), allocatable :: attr_flat(:)
    character(len=32) :: cols4(4), units4(4), cols2(2), units2(2)
    character(len=48) :: col1(1)

    if (unit_sys == -999999) return  ! silence unused-dummy-argument under -Wall -Wextra
    mann_f32 = real(area_mann, c_float)

    rc = gp_h5_dset_dims(fid, cstr_f(area_path // '/Cells Center Coordinate'), nc, d1_cc)
    if (rc /= 0 .or. nc <= 0) return
    rc = gp_h5_dset_dims(fid, cstr_f(area_path // '/Cells FacePoint Indexes'), d1_cc, max_fp)
    rc = gp_h5_dset_dims(fid, cstr_f(area_path // '/FacePoints Coordinate'), nfp, d1_fp)
    rc = gp_h5_dset_dims(fid, cstr_f(area_path // '/Faces Cell Indexes'), nf, d1_fc)

    allocate(cc(2, nc), c_fpi(max_fp, nc), fp_xy(2, nfp), f_ci(2, nf), f_fpi(2, nf))
    rc = gp_h5_read_f64(fid, cstr_f(area_path // '/Cells Center Coordinate'), cc)
    rc = gp_h5_read_i32(fid, cstr_f(area_path // '/Cells FacePoint Indexes'), c_fpi)
    rc = gp_h5_read_f64(fid, cstr_f(area_path // '/FacePoints Coordinate'), fp_xy)
    rc = gp_h5_read_i32(fid, cstr_f(area_path // '/Faces Cell Indexes'), f_ci)
    rc = gp_h5_read_i32(fid, cstr_f(area_path // '/Faces FacePoint Indexes'), f_fpi)

    allocate(f_pi(2, nf))
    f_pi = 0
    npv = 0
    if (gp_h5_path_exists(fid, cstr_f(area_path // '/Faces Perimeter Info')) /= 0) then
      rc = gp_h5_read_i32(fid, cstr_f(area_path // '/Faces Perimeter Info'), f_pi)
    end if
    if (gp_h5_path_exists(fid, cstr_f(area_path // '/Faces Perimeter Values')) /= 0) then
      rc = gp_h5_dset_dims(fid, cstr_f(area_path // '/Faces Perimeter Values'), npv, d1_pv)
      if (npv > 0) then
        allocate(pv(2, npv))
        rc = gp_h5_read_f64(fid, cstr_f(area_path // '/Faces Perimeter Values'), pv)
      end if
    end if

    allocate(old_cmin(nc), old_fmin(nf))
    old_cmin = 0.0d0; old_fmin = 0.0d0
    if (gp_h5_path_exists(fid, cstr_f(area_path // '/Cells Minimum Elevation')) /= 0) then
      rc = gp_h5_read_f64(fid, cstr_f(area_path // '/Cells Minimum Elevation'), old_cmin)
    end if
    if (gp_h5_path_exists(fid, cstr_f(area_path // '/Faces Minimum Elevation')) /= 0) then
      rc = gp_h5_read_f64(fid, cstr_f(area_path // '/Faces Minimum Elevation'), old_fmin)
    end if

    dem_dx = 10.0d0; dem_dy = 10.0d0
    if (dem_h > 0) then
      call gp_dem_get_pixel_size(dem_h, dem_dx, dem_dy)
      if (nfp > 0) then
        call gp_dem_prefetch_bbox(dem_h, minval(fp_xy(1, 1:nfp)), maxval(fp_xy(1, 1:nfp)), &
                                  minval(fp_xy(2, 1:nfp)), maxval(fp_xy(2, 1:nfp)))
      end if
    end if
    if (dem_dx <= 0.0d0) dem_dx = 10.0d0
    if (dem_dy <= 0.0d0) dem_dy = 10.0d0

    allocate(c_min_el(nc), c_area(nc), c_mann(nc), cv_info(2, nc))
    allocate(f_min_el(nf), f_lec(nf), fa_info(2, nf))
    cv_cap = max(nc * 16, 4096)
    allocate(cv_vals(2, cv_cap))
    cv_n = 0
    fa_cap = max(nf * 16, 4096)
    allocate(fa_vals(4, fa_cap))
    fa_n = 0

    nan_f32 = transfer(int(z'7FC00000', c_int32_t), 0.0_c_float)

    allocate(cell_nf(nc), cell_fidx(16, nc), f_totlen(nf), f_z0(nf), f_z1(nf), f_any_dem(nf))
    cell_nf = 0
    cell_fidx = 0
    f_totlen = 0.0d0
    f_z0 = 0.0d0
    f_z1 = 0.0d0
    f_any_dem = .false.

    ! --- Process each 2D Face FIRST so exact curved-perimeter face elevations feed into adjacent cells ---
    step_face = max(0.5d0 * min(dem_dx, dem_dy), 0.25d0)
    do f = 1, nf
      id0 = f_fpi(1, f); id1 = f_fpi(2, f)
      n_pts = 0
      if (id0 >= 0 .and. id0 < nfp) then
        n_pts = n_pts + 1; seg_x(n_pts) = fp_xy(1, id0 + 1); seg_y(n_pts) = fp_xy(2, id0 + 1)
      end if
      p0 = f_pi(1, f); pcnt = f_pi(2, f)
      if (pcnt > 0 .and. allocated(pv)) then
        do i = 1, min(pcnt, 120)
          if (p0 + i >= 1 .and. p0 + i <= npv) then
            n_pts = n_pts + 1; seg_x(n_pts) = pv(1, p0 + i); seg_y(n_pts) = pv(2, p0 + i)
          end if
        end do
      end if
      if (id1 >= 0 .and. id1 < nfp) then
        n_pts = n_pts + 1; seg_x(n_pts) = fp_xy(1, id1 + 1); seg_y(n_pts) = fp_xy(2, id1 + 1)
      end if
      if (n_pts < 2) then
        n_pts = 2; seg_x(1) = 0.0d0; seg_y(1) = 0.0d0; seg_x(2) = 1.0d0; seg_y(2) = 0.0d0
      end if

      ! Sample elevations along face segments
      face_dem = (dem_h <= 0)
      n_samp = 1
      s_pts(1) = 0.0d0
      z_pts(1) = old_fmin(f)
      if (dem_h > 0) then
        if (gp_dem_sample_z(dem_h, seg_x(1), seg_y(1), z_tmp) /= 0) then
          z_pts(1) = z_tmp; face_dem = .true.
        end if
      end if
      tot_len = 0.0d0
      do i = 1, n_pts - 1
        slen_seg = hypot(seg_x(i+1) - seg_x(i), seg_y(i+1) - seg_y(i))
        if (slen_seg <= 1.0d-9) cycle
        nx_g = max(4, min(64, int(ceiling(slen_seg / step_face))))
        if (dem_h <= 0) nx_g = 4
        do j = 1, nx_g
          if (n_samp >= 512) exit
          tot_len = tot_len + slen_seg / dble(nx_g)
          n_samp = n_samp + 1
          s_pts(n_samp) = tot_len
          xc = seg_x(i) + (seg_x(i+1) - seg_x(i)) * dble(j) / dble(nx_g)
          yc = seg_y(i) + (seg_y(i+1) - seg_y(i)) * dble(j) / dble(nx_g)
          z_pts(n_samp) = old_fmin(f)
          if (dem_h > 0) then
            if (gp_dem_sample_z(dem_h, xc, yc, z_tmp) /= 0) then
              z_pts(n_samp) = z_tmp; face_dem = .true.
            end if
          end if
        end do
      end do
      if (n_samp < 2) then
        n_samp = 2; s_pts(2) = 1.0d0; z_pts(2) = z_pts(1)
      end if

      cl = f_ci(1, f); cr = f_ci(2, f)

      fz_min = minval(z_pts(1:n_samp))
      fz_max = maxval(z_pts(1:n_samp))
      if (fz_max - fz_min < 0.05d0) fz_max = fz_min + 1.0d0

      f_totlen(f) = tot_len
      f_z0(f) = z_pts(1)
      f_z1(f) = z_pts(n_samp)
      f_any_dem(f) = face_dem
      if (cl >= 0 .and. cl < nc) then
        if (cell_nf(cl + 1) < 16) then
          cell_nf(cl + 1) = cell_nf(cl + 1) + 1
          cell_fidx(cell_nf(cl + 1), cl + 1) = f
        end if
      end if
      if (cr >= 0 .and. cr < nc .and. cr /= cl) then
        if (cell_nf(cr + 1) < 16) then
          cell_nf(cr + 1) = cell_nf(cr + 1) + 1
          cell_fidx(cell_nf(cr + 1), cr + 1) = f
        end if
      end if

      ! Compute centroid station for bottom 5% of face area
      z_cut = fz_min + 0.05d0 * (fz_max - fz_min)
      lec_s = 0.0d0; da_low = 0.0d0
      do i = 1, n_samp - 1
        dz_step = max(0.0d0, z_cut - 0.5d0 * (z_pts(i) + z_pts(i+1))) * (s_pts(i+1) - s_pts(i))
        if (dz_step > 0.0d0) then
          da_low = da_low + dz_step
          lec_s = lec_s + dz_step * 0.5d0 * (s_pts(i) + s_pts(i+1))
        end if
      end do
      if (da_low > 1.0d-12) then
        lec_s = lec_s / da_low
      else
        i = minloc(z_pts(1:n_samp), 1)
        lec_s = s_pts(i)
      end if

      nz_fine = 65
      dz_step = (fz_max - fz_min) / dble(nz_fine - 1)
      call build_face_table_fast(n_samp, s_pts(1:n_samp), z_pts(1:n_samp), fz_min, dz_step, nz_fine, &
                                 z_ftab, af_ftab, pf_ftab, nz_f)

      tol_v = max(face_atol * max(tot_len, 1.0d0), 1.0d-3 * max(tot_len, 1.0d0))
      call decimate_curve_2col(nz_f, z_ftab, af_ftab, tol_v, 64, n_keep, keep_idx)

      if (fa_n + n_keep > fa_cap) then
        fa_cap = max(fa_cap * 2, fa_n + n_keep + 1024)
        allocate(fa_buf(4, fa_cap))
        fa_buf(:, 1:fa_n) = fa_vals(:, 1:fa_n)
        call move_alloc(fa_buf, fa_vals)
      end if
      fa_info(1, f) = fa_n
      fa_info(2, f) = n_keep
      do i = 1, n_keep
        fa_n = fa_n + 1
        j = keep_idx(i)
        fa_vals(1, fa_n) = real(z_ftab(j), c_float)
        fa_vals(2, fa_n) = real(max(0.0d0, af_ftab(j)), c_float)
        fa_vals(3, fa_n) = real(max(0.0d0, pf_ftab(j)), c_float)
        fa_vals(4, fa_n) = mann_f32
      end do
      fa_vals(2:3, fa_info(1, f) + 1) = 0.0_c_float

      f_min_el(f) = real(fz_min, c_float)
      f_lec(f)    = real(lec_s, c_float)
    end do

    ! --- Process each 2D Cell ---
    allocate(z_work(12000), v_work(12000), diff_a(12002), diff_az(12002))
    step_cell = max(0.75d0 * min(dem_dx, dem_dy), 0.25d0)
    do c = 1, nc
      nv = 0
      poly_x = 0.0d0; poly_y = 0.0d0
      do i = 1, min(max_fp, 32)
        if (c_fpi(i, c) < 0 .or. c_fpi(i, c) >= nfp) exit
        nv = nv + 1
        poly_x(nv) = fp_xy(1, c_fpi(i, c) + 1)
        poly_y(nv) = fp_xy(2, c_fpi(i, c) + 1)
      end do
      parea = 0.0d0
      if (nv >= 3) then
        do i = 1, nv
          j = mod(i, nv) + 1
          parea = parea + poly_x(i) * poly_y(j) - poly_x(j) * poly_y(i)
        end do
        parea = abs(0.5d0 * parea)
      end if
      if (nv < 3 .or. parea <= 1.0d-6) then
        c_min_el(c) = nan_f32
        c_area(c)   = 0.0_c_float
        c_mann(c)   = mann_f32
        cv_info(1, c) = cv_n
        cv_info(2, c) = 0
        cycle
      end if

      xmin = minval(poly_x(1:nv)); xmax = maxval(poly_x(1:nv))
      ymin = minval(poly_y(1:nv)); ymax = maxval(poly_y(1:nv))
      xc = cc(1, c); yc = cc(2, c)

      ! Subgrid sample on and strictly inside cell polygon
      nx_g = max(5, min(28, int(ceiling((xmax - xmin) / max(step_cell, 1.0d-3))) + 1))
      ny_g = max(5, min(28, int(ceiling((ymax - ymin) / max(step_cell, 1.0d-3))) + 1))
      if (dem_h <= 0) then; nx_g = 5; ny_g = 5; end if

      any_dem = (dem_h <= 0)
      z_c = old_cmin(c)
      if (dem_h > 0) then
        if (gp_dem_sample_z(dem_h, xc, yc, z_tmp) /= 0) then
          z_c = z_tmp; any_dem = .true.
        end if
      end if

      do ix = 1, nx_g
        xgrid(ix) = xmin + (xmax - xmin) * dble(ix - 1) / dble(nx_g - 1)
      end do
      do iy = 1, ny_g
        ygrid(iy) = ymin + (ymax - ymin) * dble(iy - 1) / dble(ny_g - 1)
      end do

      call fill_poly_in_grid(nx_g, ny_g, xgrid(1:nx_g), ygrid(1:ny_g), poly_x(1:nv), poly_y(1:nv), nv, &
                             xmin, xmax, ymin, ymax, parea, in_grid(1:nx_g, 1:ny_g))
      ok_z(1:nx_g, 1:ny_g) = .false.
      zgrid(1:nx_g, 1:ny_g) = z_c
      if (dem_h > 0) then
        do iy = 1, ny_g
          do ix = 1, nx_g
            in_mask_c(ix, iy) = merge(1_c_int32_t, 0_c_int32_t, in_grid(ix, iy))
            ok_mask_c(ix, iy) = 0_c_int32_t
          end do
        end do
        n_grid_ok = gp_dem_sample_grid(dem_h, int(nx_g, c_int32_t), int(ny_g, c_int32_t), 41_c_int32_t, &
                                       xgrid, ygrid, in_mask_c, zgrid, ok_mask_c)
        if (n_grid_ok > 0) then
          any_dem = .true.
          do iy = 1, ny_g
            do ix = 1, nx_g
              ok_z(ix, iy) = (ok_mask_c(ix, iy) /= 0_c_int32_t)
            end do
          end do
        end if
      else
        do iy = 1, ny_g
          do ix = 1, nx_g
            if (in_grid(ix, iy)) ok_z(ix, iy) = .true.
          end do
        end do
      end if

      n_tri = 0
      dx_g = (xmax - xmin) / dble(nx_g - 1)
      dy_g = (ymax - ymin) / dble(ny_g - 1)
      tri_a = 0.5d0 * dx_g * dy_g
      do iy = 1, ny_g - 1
        do ix = 1, nx_g - 1
          if (.not. (ok_z(ix,iy) .or. ok_z(ix+1,iy) .or. ok_z(ix,iy+1) .or. ok_z(ix+1,iy+1))) cycle
          if (n_tri + 4 > 3400) exit
          if (ok_z(ix,iy) .and. ok_z(ix+1,iy) .and. ok_z(ix+1,iy+1)) then
            n_tri = n_tri + 1
            z1(n_tri) = zgrid(ix, iy); z2(n_tri) = zgrid(ix+1, iy); z3(n_tri) = zgrid(ix+1, iy+1)
            ta(n_tri) = tri_a
          end if
          if (ok_z(ix,iy) .and. ok_z(ix+1,iy+1) .and. ok_z(ix,iy+1)) then
            n_tri = n_tri + 1
            z1(n_tri) = zgrid(ix, iy); z2(n_tri) = zgrid(ix+1, iy+1); z3(n_tri) = zgrid(ix, iy+1)
            ta(n_tri) = tri_a
          end if
          if (.not.(ok_z(ix,iy) .and. ok_z(ix+1,iy+1))) then
            if (ok_z(ix+1,iy) .and. ok_z(ix,iy+1)) then
              if (ok_z(ix,iy)) then
                n_tri = n_tri + 1
                z1(n_tri) = zgrid(ix, iy); z2(n_tri) = zgrid(ix+1, iy); z3(n_tri) = zgrid(ix, iy+1)
                ta(n_tri) = tri_a
              else if (ok_z(ix+1,iy+1)) then
                n_tri = n_tri + 1
                z1(n_tri) = zgrid(ix+1, iy); z2(n_tri) = zgrid(ix+1, iy+1); z3(n_tri) = zgrid(ix, iy+1)
                ta(n_tri) = tri_a
              end if
            end if
          end if
          if (.not.((ok_z(ix,iy) .and. ok_z(ix+1,iy) .and. ok_z(ix+1,iy+1)) .or. &
                    (ok_z(ix,iy) .and. ok_z(ix+1,iy+1) .and. ok_z(ix,iy+1)))) then
            xq = 0.5d0 * (xgrid(ix) + xgrid(ix+1))
            yq = 0.5d0 * (ygrid(iy) + ygrid(iy+1))
            if (pt_in_or_on_poly(xq, yq, poly_x, poly_y, nv)) then
              if (dem_h > 0) then
                if (gp_dem_sample_z(dem_h, xq, yq, z_q) /= 0) then
                  any_dem = .true.
                  z_inw = z_c
                  if (ok_z(ix,iy)) then; z_inw = zgrid(ix,iy)
                  else if (ok_z(ix+1,iy)) then; z_inw = zgrid(ix+1,iy)
                  else if (ok_z(ix+1,iy+1)) then; z_inw = zgrid(ix+1,iy+1)
                  else if (ok_z(ix,iy+1)) then; z_inw = zgrid(ix,iy+1)
                  end if
                  n_tri = n_tri + 1
                  z1(n_tri) = z_q; z2(n_tri) = z_q; z3(n_tri) = z_inw
                  ta(n_tri) = 0.5d0 * tri_a
                end if
              end if
            end if
          end if
        end do
      end do

      ! Inject exact face minimums (including curved perimeter faces) as thin boundary strip triangles
      do kf = 1, cell_nf(c)
        if (n_tri >= 3590) exit
        f = cell_fidx(kf, c)
        if (.not. f_any_dem(f)) cycle
        any_dem = .true.
        fz_end0 = f_z0(f); fz_end1 = f_z1(f)
        n_tri = n_tri + 1
        z1(n_tri) = dble(f_min_el(f))
        z2(n_tri) = 0.5d0 * (fz_end0 + fz_end1)
        z3(n_tri) = z_c
        ta(n_tri) = 0.05d0 * max(f_totlen(f), 1.0d0) * min(dx_g, dy_g)
      end do

      ! Fallback: fan from cell center to vertices if subgrid missed all inside triangles
      if (n_tri == 0) then
        do i = 1, max(1, nv)
          j = mod(i, nv) + 1
          n_tri = n_tri + 1
          z1(n_tri) = z_c; z2(n_tri) = z_c; z3(n_tri) = z_c
          if (dem_h > 0) then
            if (gp_dem_sample_z(dem_h, poly_x(i), poly_y(i), z_tmp) /= 0) then
              z2(n_tri) = z_tmp; any_dem = .true.
            end if
            if (gp_dem_sample_z(dem_h, poly_x(j), poly_y(j), z_tmp) /= 0) then
              z3(n_tri) = z_tmp; any_dem = .true.
            end if
          end if
          ta(n_tri) = parea / dble(max(1, nv))
        end do
      else
        ta(1:n_tri) = ta(1:n_tri) * (parea / sum(ta(1:n_tri)))
      end if

      if (.not. any_dem) then
        c_min_el(c) = nan_f32
        c_area(c)   = real(parea, c_float)
        c_mann(c)   = mann_f32
        cv_info(1, c) = cv_n
        cv_info(2, c) = 0
        cycle
      end if

      z_min = minval(z1(1:n_tri)); z_min = min(z_min, minval(z2(1:n_tri)), minval(z3(1:n_tri)))
      z_max = maxval(z1(1:n_tri)); z_max = max(z_max, maxval(z2(1:n_tri)), maxval(z3(1:n_tri)))
      if (z_max - z_min < 0.05d0) z_max = z_min + 1.0d0

      nz_fine = 49
      dz_step = (z_max - z_min) / dble(nz_fine - 1)
      call build_cell_ve_fast(n_tri, z1(1:n_tri), z2(1:n_tri), z3(1:n_tri), ta(1:n_tri), &
                              z_min, dz_step, nz_fine, z_work, v_work, nz_c, diff_a, diff_az)

      tol_v = max(vol_tol * parea, 1.0d-3 * parea)
      call decimate_curve_2col(nz_c, z_work, v_work, tol_v, 64, n_keep, keep_idx)

      if (cv_n + n_keep > cv_cap) then
        cv_cap = max(cv_cap * 2, cv_n + n_keep + 1024)
        allocate(cv_buf(2, cv_cap))
        cv_buf(:, 1:cv_n) = cv_vals(:, 1:cv_n)
        call move_alloc(cv_buf, cv_vals)
      end if
      cv_info(1, c) = cv_n
      cv_info(2, c) = n_keep
      do i = 1, n_keep
        cv_n = cv_n + 1
        cv_vals(1, cv_n) = real(z_work(keep_idx(i)), c_float)
        cv_vals(2, cv_n) = real(max(0.0d0, v_work(keep_idx(i))), c_float)
      end do
      cv_vals(2, cv_info(1, c) + 1) = 0.0_c_float

      c_min_el(c) = real(z_min, c_float)
      c_area(c)   = real(parea, c_float)
      c_mann(c)   = mann_f32
    end do

    deallocate(z_work, v_work, diff_a, diff_az)
    deallocate(cell_nf, cell_fidx, f_totlen, f_z0, f_z1, f_any_dem)

    ! Write all 9 2D subgrid datasets & attributes
    rc = gp_h5_write_f32_1d(fid, cstr_f(area_path // '/Cells Minimum Elevation'), nc, c_min_el)
    rc = gp_h5_write_f32_1d(fid, cstr_f(area_path // '/Cells Surface Area'), nc, c_area)
    rc = gp_h5_write_f32_1d(fid, cstr_f(area_path // "/Cells Center Manning's n"), nc, c_mann)
    rc = gp_h5_write_i32_2d(fid, cstr_f(area_path // '/Cells Volume Elevation Info'), nc, 2, cv_info)
    rc = gp_h5_write_f32_2d(fid, cstr_f(area_path // '/Cells Volume Elevation Values'), cv_n, 2, cv_vals(:, 1:max(1,cv_n)))
    rc = gp_h5_write_f32_1d(fid, cstr_f(area_path // '/Faces Minimum Elevation'), nf, f_min_el)
    rc = gp_h5_write_f32_1d(fid, cstr_f(area_path // '/Faces Low Elevation Centroid'), nf, f_lec)
    rc = gp_h5_write_i32_2d(fid, cstr_f(area_path // '/Faces Area Elevation Info'), nf, 2, fa_info)
    rc = gp_h5_write_f32_2d(fid, cstr_f(area_path // '/Faces Area Elevation Values'), fa_n, 4, fa_vals(:, 1:max(1,fa_n)))

    ! Set dataset attributes cleanly
    cols2(1) = 'Elevation'; cols2(2) = 'Volume'
    units2(1) = u_len; units2(2) = u_vol
    allocate(attr_flat(2 * 16))
    call pack_str_1d(cols2, 2, 16, attr_flat)
    rc = gp_h5_set_attr_str_1d(fid, cstr_f(area_path // '/Cells Volume Elevation Values'), cstr_f('Column'), 2, 16, attr_flat)
    call pack_str_1d(units2, 2, 16, attr_flat)
    rc = gp_h5_set_attr_str_1d(fid, cstr_f(area_path // '/Cells Volume Elevation Values'), cstr_f('Units'), 2, 16, attr_flat)
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(area_path // '/Cells Volume Elevation Values'), cstr_f('Row'), cstr_f('row'))
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(area_path // '/Cells Volume Elevation Values'), cstr_f('Can Plot'), cstr_f('True'))
    deallocate(attr_flat)

    cols4(1) = 'Z'; cols4(2) = 'Area'; cols4(3) = 'Wetted Perimeter'; cols4(4) = "Manning's n"
    units4(1) = u_len; units4(2) = u_area; units4(3) = u_len; units4(4) = u_mann
    allocate(attr_flat(4 * 20))
    call pack_str_1d(cols4, 4, 20, attr_flat)
    rc = gp_h5_set_attr_str_1d(fid, cstr_f(area_path // '/Faces Area Elevation Values'), cstr_f('Column'), 4, 20, attr_flat)
    call pack_str_1d(units4, 4, 20, attr_flat)
    rc = gp_h5_set_attr_str_1d(fid, cstr_f(area_path // '/Faces Area Elevation Values'), cstr_f('Units'), 4, 20, attr_flat)
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(area_path // '/Faces Area Elevation Values'), cstr_f('Row'), cstr_f('row'))
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(area_path // '/Faces Area Elevation Values'), cstr_f('Can Plot'), cstr_f('True'))
    deallocate(attr_flat)

    allocate(attr_flat(48))
    col1(1) = 'Minimum Elevation'; call pack_str_1d(col1, 1, 48, attr_flat)
    rc = gp_h5_set_attr_str_1d(fid, cstr_f(area_path // '/Cells Minimum Elevation'), cstr_f('Column'), 1, 48, attr_flat)
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(area_path // '/Cells Minimum Elevation'), cstr_f('Row'), cstr_f('Cell'))
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(area_path // '/Cells Minimum Elevation'), cstr_f('Can Plot'), cstr_f('False'))
    rc = gp_h5_set_attr_str_1d(fid, cstr_f(area_path // '/Faces Minimum Elevation'), cstr_f('Column'), 1, 48, attr_flat)
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(area_path // '/Faces Minimum Elevation'), cstr_f('Row'), cstr_f('Face'))
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(area_path // '/Faces Minimum Elevation'), cstr_f('Can Plot'), cstr_f('False'))
    col1(1) = 'Surface Area'; call pack_str_1d(col1, 1, 48, attr_flat)
    rc = gp_h5_set_attr_str_1d(fid, cstr_f(area_path // '/Cells Surface Area'), cstr_f('Column'), 1, 48, attr_flat)
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(area_path // '/Cells Surface Area'), cstr_f('Row'), cstr_f('Cell'))
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(area_path // '/Cells Surface Area'), cstr_f('Can Plot'), cstr_f('False'))
    col1(1) = 'Centroid station for bottom 5% of the face area'; call pack_str_1d(col1, 1, 48, attr_flat)
    rc = gp_h5_set_attr_str_1d(fid, cstr_f(area_path // '/Faces Low Elevation Centroid'), cstr_f('Column'), 1, 48, attr_flat)
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(area_path // '/Faces Low Elevation Centroid'), cstr_f('Row'), cstr_f('Face'))
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(area_path // '/Faces Low Elevation Centroid'), cstr_f('Can Plot'), cstr_f('False'))
    deallocate(attr_flat)
  end subroutine preprocess_one_2d_area

  !> Douglas-Peucker-style greedy curve decimation of a 1D (z, v) table to at
  !> most min(max_keep, 128) knots while keeping linear interpolation error <= tol.
  !> Uses per-segment cached (max_err, best_k) so each split only rescans its two
  !> child sub-intervals (O(n log n_keep) instead of O(n * n_keep)).
  subroutine decimate_curve_2col(n, z, v, tol, max_keep, n_keep, keep_idx)
    integer, intent(in) :: n, max_keep
    real(8), intent(in) :: z(n), v(n), tol
    integer, intent(out) :: n_keep, keep_idx(*)
    integer :: lim, n_seg, n_kept, bs, s, l_i, r_i, mid_k, i
    integer :: seg_l(130), seg_r(130), seg_best(130)
    real(8) :: seg_err(130), best_err
    integer :: best_k

    if (n <= 0) then
      n_keep = 0
      return
    end if
    if (n == 1) then
      n_keep = 1
      keep_idx(1) = 1
      return
    end if

    lim = min(max(2, max_keep), 128)
    n_seg = 1
    seg_l(1) = 1
    seg_r(1) = n
    call scan_seg(1, n, seg_err(1), seg_best(1))
    n_kept = 2

    do while (n_kept < lim)
      best_err = -1.0d0
      best_k = 0
      bs = 0
      do s = 1, n_seg
        if (seg_best(s) > 0) then
          if (seg_err(s) > best_err .or. (abs(seg_err(s) - best_err) <= 0.0d0 .and. seg_best(s) < best_k)) then
            best_err = seg_err(s)
            best_k = seg_best(s)
            bs = s
          end if
        end if
      end do
      if (bs <= 0 .or. best_err <= tol) exit
      l_i = seg_l(bs)
      r_i = seg_r(bs)
      mid_k = best_k
      seg_l(bs) = l_i
      seg_r(bs) = mid_k
      call scan_seg(l_i, mid_k, seg_err(bs), seg_best(bs))
      n_seg = n_seg + 1
      seg_l(n_seg) = mid_k
      seg_r(n_seg) = r_i
      call scan_seg(mid_k, r_i, seg_err(n_seg), seg_best(n_seg))
      n_kept = n_kept + 1
    end do

    ! Collect endpoints of the n_seg intervals in sorted order (n_kept <= 128)
    n_keep = n_seg + 1
    do s = 1, n_seg
      keep_idx(s) = seg_l(s)
    end do
    keep_idx(n_keep) = n
    ! Insertion sort on tiny (<=128) array of knot indices
    do i = 2, n_keep
      mid_k = keep_idx(i)
      s = i - 1
      do while (s >= 1)
        if (keep_idx(s) <= mid_k) exit
        keep_idx(s + 1) = keep_idx(s)
        s = s - 1
      end do
      keep_idx(s + 1) = mid_k
    end do
  contains
    subroutine scan_seg(i_a, i_b, e_max, k_best)
      integer, intent(in) :: i_a, i_b
      real(8), intent(out) :: e_max
      integer, intent(out) :: k_best
      integer :: jj
      real(8) :: dz_ab, dv, z_a, v_a, t, v_lin, err
      e_max = -1.0d0
      k_best = 0
      if (i_b <= i_a + 1) return
      z_a = z(i_a)
      v_a = v(i_a)
      dz_ab = max(z(i_b) - z_a, 1.0d-12)
      dv = v(i_b) - v_a
      do jj = i_a + 1, i_b - 1
        t = (z(jj) - z_a) / dz_ab
        v_lin = v_a + t * dv
        err = abs(v(jj) - v_lin)
        if (err > e_max) then
          e_max = err
          k_best = jj
        end if
      end do
    end subroutine scan_seg
  end subroutine decimate_curve_2col

  ! =========================================================================
  ! 2. Pipe Networks geometry preprocessing
  ! =========================================================================
  subroutine run_pipe_preprocess(fid, is_si)
    integer(c_int64_t), intent(in) :: fid
    integer, intent(in) :: is_si

    integer(c_int32_t), parameter :: MAX_NETS = 32, MAX_COND = 20000, MAX_NODE = 20000
    integer(c_int32_t) :: n_nets, n_cond, n_node, rc, inet
    character(len=64) :: net_names(MAX_NETS)
    character(len=32), allocatable :: c_name(:), c_sys(:), n_name(:), n_sys(:)
    character(len=16), allocatable :: c_shape(:)
    real(c_double), allocatable :: c_len(:)
    real(c_float), allocatable :: c_rise(:), c_span(:), c_mann(:), c_us_el(:), c_ds_el(:), c_slp(:)
    real(c_float), allocatable :: n_inv(:), n_area(:), n_terr(:), n_depth(:)

    if (gp_h5_path_exists(fid, cstr_f('Geometry/Pipe Networks')) == 0) return
    call list_subgroups_f(fid, 'Geometry/Pipe Networks', MAX_NETS, 64, net_names, n_nets)
    if (n_nets <= 0) return

    allocate(c_name(MAX_COND), c_sys(MAX_COND), c_shape(MAX_COND), c_len(MAX_COND), &
             c_rise(MAX_COND), c_span(MAX_COND), c_mann(MAX_COND), c_us_el(MAX_COND), &
             c_ds_el(MAX_COND), c_slp(MAX_COND))
    allocate(n_name(MAX_NODE), n_sys(MAX_NODE), n_inv(MAX_NODE), n_area(MAX_NODE), &
             n_terr(MAX_NODE), n_depth(MAX_NODE))

    rc = gp_h5_read_pipe_conduits(fid, MAX_COND, n_cond, c_name, c_sys, c_shape, c_len, &
                                   c_rise, c_span, c_mann, c_us_el, c_ds_el, c_slp)
    rc = gp_h5_read_pipe_nodes(fid, MAX_NODE, n_node, n_name, n_sys, n_inv, n_area, n_terr, n_depth)

    do inet = 1, n_nets
      call preprocess_one_pipe_network(fid, 'Geometry/Pipe Networks/' // trim(net_names(inet)), is_si, &
        n_cond, c_shape, c_rise, c_span, c_mann, c_us_el, c_ds_el, &
        n_node, n_inv, n_area, n_terr, n_depth)
    end do

    deallocate(c_name, c_sys, c_shape, c_len, c_rise, c_span, c_mann, c_us_el, c_ds_el, c_slp)
    deallocate(n_name, n_sys, n_inv, n_area, n_terr, n_depth)
  end subroutine run_pipe_preprocess

  subroutine preprocess_one_pipe_network(fid, net_path, is_si, n_cond, c_shape, c_rise, c_span, c_mann, &
                                         c_us_el, c_ds_el, n_node, n_inv, n_area, n_terr, n_depth)
    integer(c_int64_t), intent(in) :: fid
    character(len=*), intent(in) :: net_path
    integer, intent(in) :: is_si, n_cond, n_node
    character(len=16), intent(in) :: c_shape(*)
    real(c_float), intent(in) :: c_rise(*), c_span(*), c_mann(*), c_us_el(*), c_ds_el(*)
    real(c_float), intent(in) :: n_inv(*), n_area(*), n_terr(*), n_depth(*)

    integer(c_int32_t) :: ncells, nfaces, d1, npoly, rc, i, j, k, cidx, nidx, n_us, n_ds
    integer(c_int32_t), allocatable :: cell_ids(:,:), cus_info(:,:), cus_vals(:), cds_info(:,:), cds_vals(:)
    integer(c_int32_t), allocatable :: f_cid(:), f_cus(:), f_cds(:), f_poly_info(:,:)
    real(c_float), allocatable :: f_sta(:), f_el(:), f_nx(:), f_ny(:)
    real(c_double), allocatable :: f_poly_pts(:,:)
    integer(c_int32_t), allocatable :: f_shape_idx(:), f_prop_idx(:), f_cond_idx(:), c_prop_idx(:)
    real(c_float), allocatable :: c_us_f_el(:), c_ds_f_el(:), c_min_el(:), c_area(:), c_min_el_ds(:)
    integer(c_int32_t), allocatable :: sp_info(:,:), fp_info(:,:), cp_info(:,:)
    real(c_float), allocatable :: sp_vals(:,:), fp_vals(:,:), cp_vals(:,:)
    real(8) :: g, rise, span, nval, R, dx_n, dy_n, d, th, area_v, wp_v, tw_v, vcrit
    real(8) :: dmax_c, d_k, dz_drop, c_len_sub, area_c, vol_k, nan_val
    real(c_float) :: nan32
    integer :: n_sp, n_fp, n_cp, f0, f1, u, n_uniq, u_found
    logical :: has_pipe_tables
    character(len=16), allocatable :: u_shp(:)
    real(8), allocatable :: u_rise(:), u_span(:), u_nval(:)
    character(len=16) :: shp, u_len, u_area, u_vol, u_vel
    character(len=32) :: fcols(6), funits(6), ccols(2), cunits(2), scols(2)
    character(len=1, kind=c_char), allocatable :: attr_flat(:)

    has_pipe_tables = dset_nonempty(fid, net_path // '/Face Property Table')
    if (has_pipe_tables) has_pipe_tables = dset_nonempty(fid, net_path // '/Cell Property Table')
    if (has_pipe_tables) has_pipe_tables = dset_nonempty(fid, net_path // '/Face Property Table Values')
    if (has_pipe_tables) has_pipe_tables = dset_nonempty(fid, net_path // '/Cell Property Table Values')
    if (has_pipe_tables) return

    rc = gp_h5_dset_dims(fid, cstr_f(net_path // '/Cells Node and Conduit IDs'), ncells, d1)
    rc = gp_h5_dset_dims(fid, cstr_f(net_path // '/Faces Conduit ID and Stations'), nfaces, d1)
    if (ncells <= 0 .or. nfaces <= 0) return

    g = merge(9.80665d0, 32.174d0, is_si /= 0)
    nan_val = 0.0d0; nan_val = nan_val / nan_val
    nan32 = real(nan_val, c_float)

    allocate(cell_ids(2, ncells), cus_info(2, ncells), cds_info(2, ncells))
    rc = gp_h5_read_i32(fid, cstr_f(net_path // '/Cells Node and Conduit IDs'), cell_ids)
    rc = gp_h5_read_i32(fid, cstr_f(net_path // '/Cells US Face Indices Info'), cus_info)
    rc = gp_h5_read_i32(fid, cstr_f(net_path // '/Cells DS Face Indices Info'), cds_info)
    rc = gp_h5_dset_dims(fid, cstr_f(net_path // '/Cells US Face Indices Values'), n_us, d1)
    allocate(cus_vals(max(1, n_us)))
    if (n_us > 0) rc = gp_h5_read_i32(fid, cstr_f(net_path // '/Cells US Face Indices Values'), cus_vals)
    rc = gp_h5_dset_dims(fid, cstr_f(net_path // '/Cells DS Face Indices Values'), n_ds, d1)
    allocate(cds_vals(max(1, n_ds)))
    if (n_ds > 0) rc = gp_h5_read_i32(fid, cstr_f(net_path // '/Cells DS Face Indices Values'), cds_vals)

    allocate(f_cid(nfaces), f_sta(nfaces), f_cus(nfaces), f_cds(nfaces), f_el(nfaces))
    rc = gp_h5_read_pipe_faces_meta(fid, cstr_f(net_path // '/Faces Conduit ID and Stations'), nfaces, &
                                    f_cid, f_sta, f_cus, f_cds, f_el)

    allocate(f_poly_info(4, nfaces))
    rc = gp_h5_dset_dims(fid, cstr_f(net_path // '/Face Polylines Points'), npoly, d1)
    allocate(f_poly_pts(3, max(1, npoly)))
    if (gp_h5_path_exists(fid, cstr_f(net_path // '/Face Polylines Info')) /= 0) then
      rc = gp_h5_read_i32(fid, cstr_f(net_path // '/Face Polylines Info'), f_poly_info)
      rc = gp_h5_read_f64(fid, cstr_f(net_path // '/Face Polylines Points'), f_poly_pts)
    else
      f_poly_info = 0; f_poly_pts = 0.0d0
    end if

    allocate(f_nx(nfaces), f_ny(nfaces), f_shape_idx(nfaces), f_prop_idx(nfaces), f_cond_idx(nfaces))
    allocate(sp_info(2, nfaces), sp_vals(2, nfaces * 23))
    allocate(fp_info(2, nfaces), fp_vals(6, nfaces * 17))
    allocate(u_shp(nfaces), u_rise(nfaces), u_span(nfaces), u_nval(nfaces))
    n_sp = 0; n_fp = 0; n_uniq = 0

    do i = 1, nfaces
      ! Normal from Face Polylines Points: (-(y1-y0), (x1-x0))
      k = f_poly_info(1, i) + 1
      j = f_poly_info(2, i)
      if (j >= 2 .and. k >= 1 .and. k + j - 1 <= npoly) then
        dx_n = f_poly_pts(1, k + j - 1) - f_poly_pts(1, k)
        dy_n = f_poly_pts(2, k + j - 1) - f_poly_pts(2, k)
        f_nx(i) = real(-dy_n, c_float)
        f_ny(i) = real( dx_n, c_float)
      else
        f_nx(i) = 1.0_c_float; f_ny(i) = 0.0_c_float
      end if

      cidx = f_cid(i) + 1
      f_cond_idx(i) = f_cid(i)
      if (cidx >= 1 .and. cidx <= n_cond) then
        rise = max(0.05d0, dble(c_rise(cidx)))
        span = max(0.05d0, dble(c_span(cidx)))
        nval = max(0.001d0, dble(c_mann(cidx)))
        shp  = c_shape(cidx)
      else
        rise = 1.0d0; span = 1.0d0; nval = 0.013d0; shp = 'Circular'
      end if

      u_found = 0
      do u = 1, n_uniq
        if (u_shp(u) == shp .and. abs(u_rise(u) - rise) <= 1.0d-4 .and. &
            abs(u_span(u) - span) <= 1.0d-4 .and. abs(u_nval(u) - nval) <= 1.0d-5) then
          u_found = u; exit
        end if
      end do
      if (u_found > 0) then
        f_shape_idx(i) = u_found - 1
        f_prop_idx(i)  = u_found - 1
        cycle
      end if

      n_uniq = n_uniq + 1
      u_shp(n_uniq) = shp; u_rise(n_uniq) = rise; u_span(n_uniq) = span; u_nval(n_uniq) = nval

      f_shape_idx(i) = n_sp
      n_sp = n_sp + 1
      sp_info(1, n_sp) = (n_sp - 1) * 23
      sp_info(2, n_sp) = 23
      R = 0.5d0 * rise
      do k = 1, 23
        th = (dble(k) - 0.5d0) * (2.0d0 * acos(-1.0d0) / 22.0d0)
        if (shp(1:3) == 'Box' .or. shp(1:4) == 'Rect') then
          sp_vals(1, (n_sp - 1)*23 + k) = real(0.5d0 * span * cos(th), c_float)
          sp_vals(2, (n_sp - 1)*23 + k) = real(0.5d0 * rise * (1.0d0 + sin(th)), c_float)
        else
          sp_vals(1, (n_sp - 1)*23 + k) = real(0.5d0 * span * cos(th), c_float)
          sp_vals(2, (n_sp - 1)*23 + k) = real(R * (1.0d0 + sin(th)), c_float)
        end if
      end do

      f_prop_idx(i) = n_fp
      n_fp = n_fp + 1
      fp_info(1, n_fp) = (n_fp - 1) * 17
      fp_info(2, n_fp) = 17
      do k = 1, 17
        d = 0.5d0 * rise * (1.0d0 - cos(dble(k - 1) * acos(-1.0d0) / 16.0d0))
        if (k == 1) d = 0.0d0
        if (k == 17) d = rise
        call eval_pipe_section(shp, rise, span, d, area_v, wp_v, tw_v)
        if (area_v > 1.0d-9 .and. tw_v > 1.0d-6) then
          vcrit = sqrt(g * area_v / tw_v)
        else
          vcrit = 0.0d0
        end if
        j = (n_fp - 1)*17 + k
        fp_vals(1, j) = real(d, c_float)
        fp_vals(2, j) = real(area_v, c_float)
        fp_vals(3, j) = real(wp_v, c_float)
        fp_vals(4, j) = real(tw_v, c_float)
        fp_vals(5, j) = real(vcrit, c_float)
        fp_vals(6, j) = real(nval, c_float)
      end do
    end do
    deallocate(u_shp, u_rise, u_span, u_nval)

    ! --- Cell Property Table ---
    allocate(c_us_f_el(ncells), c_ds_f_el(ncells), c_min_el(ncells), c_area(ncells), &
             c_prop_idx(ncells), c_min_el_ds(ncells))
    allocate(cp_info(2, ncells), cp_vals(2, ncells * 10))
    n_cp = 0

    do i = 1, ncells
      nidx = cell_ids(1, i) + 1
      cidx = cell_ids(2, i) + 1
      c_prop_idx(i) = n_cp
      n_cp = n_cp + 1
      cp_info(1, n_cp) = (n_cp - 1) * 10
      cp_info(2, n_cp) = 10

      if (cidx >= 1 .and. cidx <= n_cond) then
        rise = max(0.05d0, dble(c_rise(cidx)))
        span = max(0.05d0, dble(c_span(cidx)))
        shp  = c_shape(cidx)
        ! US / DS face elevations
        if (cus_info(2, i) > 0 .and. cus_info(1, i) >= 0 .and. cus_info(1, i) + 1 <= n_us) then
          f0 = cus_vals(cus_info(1, i) + 1) + 1
          if (f0 >= 1 .and. f0 <= nfaces) then
            c_us_f_el(i) = f_el(f0)
          else
            c_us_f_el(i) = c_us_el(cidx)
          end if
        else
          c_us_f_el(i) = c_us_el(cidx)
        end if
        if (cds_info(2, i) > 0 .and. cds_info(1, i) >= 0 .and. cds_info(1, i) + 1 <= n_ds) then
          f1 = cds_vals(cds_info(1, i) + 1) + 1
          if (f1 >= 1 .and. f1 <= nfaces) then
            c_ds_f_el(i) = f_el(f1)
          else
            c_ds_f_el(i) = c_ds_el(cidx)
          end if
        else
          c_ds_f_el(i) = c_ds_el(cidx)
        end if
        c_min_el(i) = min(c_us_f_el(i), c_ds_f_el(i))
        dz_drop = abs(dble(c_us_f_el(i)) - dble(c_ds_f_el(i)))
        ! Subcell length from face stations
        c_len_sub = 10.0d0
        if (cus_info(2, i) > 0 .and. cus_info(1, i) >= 0 .and. cus_info(1, i) + 1 <= n_us .and. &
            cds_info(2, i) > 0 .and. cds_info(1, i) >= 0 .and. cds_info(1, i) + 1 <= n_ds) then
          f0 = cus_vals(cus_info(1, i) + 1) + 1
          f1 = cds_vals(cds_info(1, i) + 1) + 1
          if (f0 >= 1 .and. f0 <= nfaces .and. f1 >= 1 .and. f1 <= nfaces) then
            c_len_sub = max(0.1d0, abs(dble(f_sta(f1)) - dble(f_sta(f0))))
          end if
        end if
        c_area(i) = real(c_len_sub * span, c_float)
        dmax_c = rise + dz_drop
        do k = 1, 10
          d_k = dmax_c * dble(k - 1) / 9.0d0
          ! Integrate sloped conduit sub-cell volume along 8 slices
          vol_k = 0.0d0
          do j = 1, 8
            d = d_k - dz_drop * (dble(j) - 0.5d0) / 8.0d0
            if (d > 0.0d0) then
              call eval_pipe_section(shp, rise, span, min(d, rise), area_v, wp_v, tw_v)
              vol_k = vol_k + area_v * (c_len_sub / 8.0d0)
            end if
          end do
          cp_vals(1, (n_cp - 1)*10 + k) = real(vol_k, c_float)
          cp_vals(2, (n_cp - 1)*10 + k) = real(d_k, c_float)
        end do
      else if (nidx >= 1 .and. nidx <= n_node) then
        c_us_f_el(i) = nan32; c_ds_f_el(i) = nan32
        c_min_el(i)  = n_inv(nidx)
        area_c = max(0.1d0, dble(n_area(nidx)))
        c_area(i)    = real(area_c, c_float)
        dmax_c = max(0.5d0, dble(n_depth(nidx)))
        if (n_terr(nidx) > n_inv(nidx)) dmax_c = dble(n_terr(nidx) - n_inv(nidx))
        do k = 1, 10
          d_k = dmax_c * dble(k - 1) / 9.0d0
          cp_vals(1, (n_cp - 1)*10 + k) = real(area_c * d_k, c_float)
          cp_vals(2, (n_cp - 1)*10 + k) = real(d_k, c_float)
        end do
      else
        c_us_f_el(i) = nan32; c_ds_f_el(i) = nan32
        c_min_el(i) = 0.0_c_float; c_area(i) = 1.0_c_float
        do k = 1, 10
          cp_vals(1, (n_cp - 1)*10 + k) = real(dble(k - 1), c_float)
          cp_vals(2, (n_cp - 1)*10 + k) = real(dble(k - 1), c_float)
        end do
      end if
      c_min_el_ds(i) = c_min_el(i)
    end do

    ! Write all Pipe property table datasets
    rc = gp_h5_write_pipe_face_shape_pts(fid, cstr_f(net_path // '/Face Shape Points'), nfaces, f_shape_idx)
    rc = gp_h5_write_i32_2d(fid, cstr_f(net_path // '/Face Shape Points Info'), n_sp, 2, sp_info)
    rc = gp_h5_write_f32_2d(fid, cstr_f(net_path // '/Face Shape Points Values'), n_sp * 23, 2, sp_vals)
    rc = gp_h5_write_pipe_face_prop_tbl(fid, cstr_f(net_path // '/Face Property Table'), nfaces, &
                                        f_nx, f_ny, f_el, f_prop_idx, f_cond_idx)
    rc = gp_h5_write_i32_2d(fid, cstr_f(net_path // '/Face Property Table Info'), n_fp, 2, fp_info)
    rc = gp_h5_write_f32_2d(fid, cstr_f(net_path // '/Face Property Table Values'), n_fp * 17, 6, fp_vals)
    rc = gp_h5_write_pipe_cell_prop_tbl(fid, cstr_f(net_path // '/Cell Property Table'), ncells, &
                                        c_us_f_el, c_ds_f_el, c_min_el, c_area, c_prop_idx)
    rc = gp_h5_write_i32_2d(fid, cstr_f(net_path // '/Cell Property Table Info'), n_cp, 2, cp_info)
    rc = gp_h5_write_f32_2d(fid, cstr_f(net_path // '/Cell Property Table Values'), n_cp * 10, 2, cp_vals)
    rc = gp_h5_write_f32_1d(fid, cstr_f(net_path // '/Cells Minimum Elevations'), ncells, c_min_el_ds)

    ! Units and metadata attributes
    if (is_si /= 0) then; u_len = 'm'; u_area = 'm^2'; u_vol = 'm^3'; u_vel = 'm/s'
    else; u_len = 'ft'; u_area = 'ft^2'; u_vol = 'ft^3'; u_vel = 'ft/s'; end if

    fcols = (/'Depth        ', 'Area         ', 'WP           ', 'Top Width    ', 'Crit Velocity', 'n            '/)
    funits = (/u_len, u_area, u_len, u_len, u_vel, 's/m^(1/3)       '/)
    allocate(attr_flat(6 * 16))
    call pack_str_1d(fcols, 6, 16, attr_flat)
    rc = gp_h5_set_attr_str_1d(fid, cstr_f(net_path // '/Face Property Table Values'), cstr_f('Column'), 6, 16, attr_flat)
    call pack_str_1d(funits, 6, 16, attr_flat)
    rc = gp_h5_set_attr_str_1d(fid, cstr_f(net_path // '/Face Property Table Values'), cstr_f('Units'), 6, 16, attr_flat)
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(net_path // '/Face Property Table Values'), cstr_f('Row'), cstr_f('row'))
    deallocate(attr_flat)

    ccols = (/'Volume', 'Depth '/); cunits = (/u_vol, u_len/)
    allocate(attr_flat(2 * 8))
    call pack_str_1d(ccols, 2, 8, attr_flat)
    rc = gp_h5_set_attr_str_1d(fid, cstr_f(net_path // '/Cell Property Table Values'), cstr_f('Column'), 2, 8, attr_flat)
    call pack_str_1d(cunits, 2, 8, attr_flat)
    rc = gp_h5_set_attr_str_1d(fid, cstr_f(net_path // '/Cell Property Table Values'), cstr_f('Units'), 2, 8, attr_flat)
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(net_path // '/Cell Property Table Values'), cstr_f('Row'), cstr_f('row'))
    deallocate(attr_flat)

    scols = (/'x', 'y'/)
    allocate(attr_flat(2 * 4))
    call pack_str_1d(scols, 2, 4, attr_flat)
    rc = gp_h5_set_attr_str_1d(fid, cstr_f(net_path // '/Face Shape Points Values'), cstr_f('Column'), 2, 4, attr_flat)
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(net_path // '/Face Shape Points Values'), cstr_f('Row'), cstr_f('row'))
    deallocate(attr_flat)

    rc = gp_h5_set_attr_timestamp(fid, cstr_f(net_path), cstr_f('Property Tables Last Computed'))
  end subroutine preprocess_one_pipe_network

  !> Compute cross-sectional area, wetted perimeter, and top width for a
  !> closed pipe or box culvert conduit at flow depth `d_in` (0 .. rise).
  subroutine eval_pipe_section(shp, rise, span, d_in, area_v, wp_v, tw_v)
    character(len=*), intent(in) :: shp
    real(8), intent(in) :: rise, span, d_in
    real(8), intent(out) :: area_v, wp_v, tw_v
    real(8) :: d, R, theta, rx, ry, frac, pi
    logical :: is_box
    pi = acos(-1.0d0)
    d = max(0.0d0, min(d_in, rise))
    if (d <= 0.0d0) then
      area_v = 0.0d0; wp_v = 0.0d0; tw_v = 0.0d0; return
    end if
    is_box = .false.
    if (len(shp) >= 3) then
      if (shp(1:3) == 'Box') is_box = .true.
    end if
    if (.not. is_box .and. len(shp) >= 4) then
      if (shp(1:4) == 'Rect') is_box = .true.
    end if
    if (is_box) then
      area_v = span * d
      wp_v = span + 2.0d0 * d
      if (d >= rise - 1.0d-7) wp_v = 2.0d0 * (span + rise)
      tw_v = merge(0.0d0, span, d >= rise - 1.0d-7)
    else
      ! Circular or Elliptical/Arch scaled from unit circle
      R = 0.5d0 * rise
      frac = max(-1.0d0, min(1.0d0, 1.0d0 - d / R))
      theta = 2.0d0 * acos(frac)
      rx = 0.5d0 * span; ry = 0.5d0 * rise
      area_v = 0.5d0 * rx * ry * (theta - sin(theta))
      wp_v = 0.5d0 * (rx + ry) * theta
      tw_v = 2.0d0 * rx * sin(0.5d0 * theta)
      if (d >= rise - 1.0d-7) then
        area_v = pi * rx * ry
        wp_v = pi * (rx + ry)
        tw_v = 0.0d0
      end if
    end if
  end subroutine eval_pipe_section

  ! =========================================================================
  ! 3. Remaining structure HTAB rating curves (Bridges / Culverts / Gates / Weirs)
  ! =========================================================================
  subroutine run_missing_structure_htabs(fid, is_si, max_xs, n_xs, xs_riv, xs_rch, xs_rs, &
      xs_npts, xs_sta, xs_elv, xs_n_sta, xs_n_val, xs_n_count, n_rcf_done, rcf_done_nodes, &
      xs_ct, xs_ex, xs_lc, xs_nin, xs_l, xs_r, xs_trigger, xs_perm, xs_lb, xs_rb)
    real(8), intent(in) :: xs_lb(*),xs_rb(*),xs_ct(*),xs_ex(*),xs_lc(*),xs_l(16,*),xs_r(16,*),xs_trigger(16,*)
    integer,intent(in) :: xs_nin(*),xs_perm(16,*)
    integer(c_int64_t), intent(in) :: fid
    integer, intent(in) :: is_si, max_xs, n_xs, n_rcf_done
    character(len=*), intent(in) :: xs_riv(max_xs), xs_rch(max_xs), xs_rs(max_xs)
    integer, intent(in) :: xs_npts(max_xs)
    real(8), intent(in) :: xs_sta(600, max_xs), xs_elv(600, max_xs)
    real(8), intent(in) :: xs_n_sta(32, max_xs), xs_n_val(32, max_xs)
    integer, intent(in) :: xs_n_count(*)
    integer, intent(in) :: rcf_done_nodes(*)

    integer(c_int32_t), parameter :: MAX_ST = 512, MAX_SUB = 1024
    integer(c_int32_t) :: n_st, n_ti, n_bc, n_pr, n_cu, n_gt, rc, i, k, n_prof, d1, n_pdat, n_sub_tot
    integer(c_int32_t) :: snn_id(MAX_ST), culv_grps(MAX_ST), gate_grps(MAX_ST), &
      ff_pts(MAX_ST), rc_cnt(MAX_ST), rc_pts(MAX_ST), use_ovr(MAX_ST), pressure_eg(MAX_ST)
    character(len=16) :: st_type(MAX_ST), st_riv(MAX_ST), st_rch(MAX_ST)
    character(len=64) :: st_grp(MAX_ST)
    character(len=8)  :: st_rs(MAX_ST)
    real(c_float) :: us_dist(MAX_ST), w_wid(MAX_ST), w_subm(MAX_ST), w_minel(MAX_ST), w_coef(MAX_ST), &
      hw_max(MAX_ST), tw_max(MAX_ST), q_max(MAX_ST), br_c(MAX_ST), br_e(MAX_ST), &
      us_lb(MAX_ST), us_rb(MAX_ST), ds_lb(MAX_ST), ds_rb(MAX_ST), &
      u_ils(MAX_ST), u_ile(MAX_ST), u_irs(MAX_ST), u_ire(MAX_ST), &
      d_ils(MAX_ST), d_ile(MAX_ST), d_irs(MAX_ST), d_ire(MAX_ST)

    integer(c_int32_t) :: uxi(MAX_ST), uxc(MAX_ST), ubi(MAX_ST), ubc(MAX_ST), uwi(MAX_ST), uwc(MAX_ST), &
      uli(MAX_ST), ulc(MAX_ST), dxi(MAX_ST), dxc(MAX_ST), dbi(MAX_ST), dbc(MAX_ST), dwi(MAX_ST), dwc(MAX_ST), &
      dli(MAX_ST), dlc(MAX_ST), umi(MAX_ST), umc(MAX_ST), dmi(MAX_ST), dmc(MAX_ST)

    integer(c_int32_t) :: bc_sid(MAX_ST), bc_lss(MAX_ST), bc_umom(MAX_ST), bc_uyarn(MAX_ST), bc_hss(MAX_ST)
    real(c_float) :: bc_mcd(MAX_ST), bc_yk(MAX_ST), bc_sicd(MAX_ST), bc_siocd(MAX_ST), bc_lcw(MAX_ST)

    integer(c_int32_t) :: pr_sid(MAX_SUB), pr_idx(MAX_SUB), pr_cnt(MAX_SUB)
    real(c_float) :: pr_uss(MAX_SUB), pr_dss(MAX_SUB)

    integer(c_int32_t) :: cu_sid(MAX_SUB), cu_shp(MAX_SUB), cu_bar(MAX_SUB), cu_cht(MAX_SUB), cu_scl(MAX_SUB)
    real(c_float) :: cu_rise(MAX_SUB), cu_span(MAX_SUB), cu_len(MAX_SUB), cu_mt(MAX_SUB), cu_mb(MAX_SUB), &
      cu_ent(MAX_SUB), cu_ext(MAX_SUB), cu_usi(MAX_SUB), cu_dsi(MAX_SUB)

    integer(c_int32_t) :: gt_sid(MAX_SUB), gt_meth(MAX_SUB), gt_open(MAX_SUB)
    real(c_float) :: gt_wid(MAX_SUB), gt_ht(MAX_SUB), gt_inv(MAX_SUB), gt_sc(MAX_SUB), &
      gt_rc(MAX_SUB), gt_oc(MAX_SUB), gt_wc(MAX_SUB)

    real(c_float), allocatable :: prof_data(:,:), pier_data(:,:)
    character(len=128) :: tbl_name, tbl_path, sub_names(MAX_ST)
    logical :: already_done, eligible
    integer :: n_added, ib_num

    if (gp_h5_path_exists(fid, cstr_f('Geometry/Structures/Attributes')) == 0) return

    rc = gp_h5_read_struct_full(fid, MAX_ST, n_st, snn_id, st_type, st_grp, st_riv, st_rch, st_rs, &
      us_dist, w_wid, w_subm, w_minel, w_coef, culv_grps, gate_grps, ff_pts, rc_cnt, rc_pts, &
      hw_max, tw_max, q_max, br_c, br_e, use_ovr, pressure_eg, us_lb, us_rb, ds_lb, ds_rb, &
      u_ils, u_ile, u_irs, u_ire, d_ils, d_ile, d_irs, d_ire)
    if (rc /= 0 .or. n_st <= 0) return

    n_ti = 0; n_bc = 0; n_pr = 0; n_cu = 0; n_gt = 0
    rc = gp_h5_read_struct_table_info(fid, MAX_ST, n_ti, uxi, uxc, ubi, ubc, uwi, uwc, uli, ulc, &
      dxi, dxc, dbi, dbc, dwi, dwc, dli, dlc, umi, umc, dmi, dmc)
    rc = gp_h5_read_struct_bridge_coef(fid, MAX_ST, n_bc, bc_sid, bc_lss, bc_umom, bc_mcd, bc_uyarn, &
      bc_yk, bc_hss, bc_sicd, bc_siocd, bc_lcw)
    rc = gp_h5_read_struct_piers(fid, MAX_SUB, n_pr, pr_sid, pr_uss, pr_dss, pr_idx, pr_cnt)
    rc = gp_h5_read_struct_culverts(fid, MAX_SUB, n_cu, cu_sid, cu_shp, cu_rise, cu_span, cu_len, &
      cu_mt, cu_mb, cu_ent, cu_ext, cu_usi, cu_dsi, cu_bar, cu_cht, cu_scl)
    rc = gp_h5_read_struct_gates(fid, MAX_SUB, n_gt, gt_sid, gt_wid, gt_ht, gt_inv, gt_meth, &
      gt_sc, gt_rc, gt_oc, gt_wc, gt_open)

    n_prof = 0; n_pdat = 0
    if (gp_h5_path_exists(fid, cstr_f('Geometry/Structures/Profile Data')) /= 0) then
      rc = gp_h5_dset_dims(fid, cstr_f('Geometry/Structures/Profile Data'), n_prof, d1)
      if (n_prof > 0) then
        allocate(prof_data(2, n_prof))
        rc = gp_h5_read_f32(fid, cstr_f('Geometry/Structures/Profile Data'), prof_data)
      end if
    end if
    if (.not. allocated(prof_data)) allocate(prof_data(2, 1))

    if (gp_h5_path_exists(fid, cstr_f('Geometry/Structures/Pier Data')) /= 0) then
      rc = gp_h5_dset_dims(fid, cstr_f('Geometry/Structures/Pier Data'), n_pdat, d1)
      if (n_pdat > 0) then
        allocate(pier_data(2, n_pdat))
        rc = gp_h5_read_f32(fid, cstr_f('Geometry/Structures/Pier Data'), pier_data)
      end if
    end if
    if (.not. allocated(pier_data)) allocate(pier_data(2, 1))

    rc = gp_h5_ensure_group(fid, cstr_f('/Geometry/Structures/Property Tables'))
    n_added = 0; ib_num = n_rcf_done

    do i = 1, n_st
      tbl_name = trim(adjustl(st_grp(i)))
      if (len_trim(tbl_name) == 0) then
        tbl_name = trim(adjustl(st_riv(i))) // ', ' // trim(adjustl(st_rch(i))) // &
                   ' (' // trim(adjustl(st_rs(i))) // ')'
      end if
      tbl_path = 'Geometry/Structures/Property Tables/' // trim(tbl_name)

      already_done = .false.
      do k = 1, n_rcf_done
        if (rcf_done_nodes(k) == snn_id(i)) already_done = .true.
      end do
      if (.not. already_done) then
        if (dset_nonempty(fid, trim(tbl_path) // '/Info')) then
          if (dset_nonempty(fid, trim(tbl_path) // '/Values')) already_done = .true.
        end if
      end if
      if (already_done) cycle

      ! Determine eligibility: Bridge/Culvert or any structure explicitly requesting override HTAB curves
      eligible = (st_type(i)(1:6) == 'Bridge' .or. st_type(i)(1:7) == 'Culvert' .or. use_ovr(i) /= 0)
      if (.not. eligible) cycle
      if (ff_pts(i) <= 1 .or. rc_cnt(i) < 1) cycle

      ib_num = ib_num + 1
      call compute_and_write_one_struct_htab(fid, is_si, i, ib_num, snn_id(i), st_type(i), trim(tbl_path), &
        n_prof, prof_data, n_pdat, pier_data, &
        n_ti, uxi, uxc, ubi, ubc, uwi, uwc, uli, ulc, dxi, dxc, umi, umc, &
        n_bc, bc_sid, bc_lss, bc_umom, bc_uyarn, bc_hss, bc_sicd, bc_siocd, &
        n_pr, pr_sid, pr_uss, pr_idx, pr_cnt, &
        n_cu, cu_sid, cu_shp, cu_rise, cu_span, cu_len, cu_mt, cu_ent, cu_ext, cu_usi, cu_dsi, cu_bar, cu_cht, cu_scl, cu_mb, &
        n_gt, gt_sid, gt_wid, gt_ht, gt_inv, gt_oc, gt_open, &
        us_dist(i), w_wid(i), w_subm(i), w_minel(i), w_coef(i), br_c(i), br_e(i), pressure_eg(i), &
        ff_pts(i), rc_cnt(i), rc_pts(i), hw_max(i), tw_max(i), q_max(i), &
        us_lb(i), us_rb(i), ds_lb(i), ds_rb(i), &
        max_xs, n_xs, xs_riv, xs_rch, xs_rs, xs_npts, xs_sta, xs_elv, xs_n_sta, xs_n_val, xs_n_count, &
        st_riv(i), st_rch(i), st_rs(i), &
        xs_ct, xs_ex, xs_lc, xs_nin, xs_l, xs_r, xs_trigger, xs_perm, xs_lb, xs_rb)
      n_added = n_added + 1
    end do

    if (n_added > 0) then
      n_sub_tot = 0
      call list_subgroups_f(fid, 'Geometry/Structures/Property Tables', MAX_ST, 128, sub_names, n_sub_tot)
      if (n_sub_tot > n_rcf_done) then
        rc = gp_h5_set_attr_i32(fid, cstr_f('Geometry/Structures/Property Tables'), cstr_f('NRCF'), max(ib_num, n_sub_tot))
      end if
    end if
    deallocate(prof_data, pier_data)
  end subroutine run_missing_structure_htabs

  !> Build and write free-flow and submerged family rating curves for one
  !> hydraulic structure (bridge, culvert, weir, or gated opening).
  subroutine compute_and_write_one_struct_htab(fid, is_si, st_idx, ib_num, snn_id, st_type, tbl_path, &
      n_prof, prof_data, n_pdat, pier_data, &
      n_ti, uxi, uxc, ubi, ubc, uwi, uwc, uli, ulc, dxi, dxc, umi, umc, &
      n_bc, bc_sid, bc_lss, bc_umom, bc_uyarn, bc_hss, bc_sicd, bc_siocd, &
      n_pr, pr_sid, pr_uss, pr_idx, pr_cnt, &
      n_cu, cu_sid, cu_shp, cu_rise, cu_span, cu_len, cu_mt, cu_ent, cu_ext, cu_usi, cu_dsi, cu_bar, cu_cht, cu_scl, cu_mb, &
      n_gt, gt_sid, gt_wid, gt_ht, gt_inv, gt_oc, gt_open, &
      us_dist, w_wid, w_subm, w_minel, w_coef, br_c, br_e, pressure_eg, &
      n_ff_in, n_rc_in, n_rc_pts_in, hw_max_in, tw_max_in, q_max_in, &
      us_lb, us_rb, ds_lb, ds_rb, &
      max_xs, n_xs, xs_riv, xs_rch, xs_rs, xs_npts, xs_sta, xs_elv, xs_n_sta, xs_n_val, xs_n_count, &
      st_riv, st_rch, st_rs, &
      xs_ct, xs_ex, xs_lc, xs_nin, xs_l, xs_r, xs_trigger, xs_perm, xs_lb, xs_rb)
    real(8), intent(in) :: xs_lb(*),xs_rb(*),xs_ct(*),xs_ex(*),xs_lc(*),xs_l(16,*),xs_r(16,*),xs_trigger(16,*)
    integer,intent(in) :: xs_nin(*),xs_perm(16,*)
    integer(c_int32_t),intent(in) :: pressure_eg
    type(bridge_reach) :: reach
    integer :: side,ix
    integer(c_int64_t), intent(in) :: fid
    integer, intent(in) :: is_si, st_idx, ib_num, snn_id, n_prof, n_pdat, n_ti, n_bc, n_pr, n_cu, n_gt
    character(len=*), intent(in) :: st_type, tbl_path, st_riv, st_rch, st_rs
    real(c_float), intent(in) :: prof_data(2,*), pier_data(2,*)
    integer(c_int32_t), intent(in) :: uxi(*), uxc(*), ubi(*), ubc(*), uwi(*), uwc(*), uli(*), ulc(*), &
      dxi(*), dxc(*), umi(*), umc(*), &
      bc_sid(*), pr_sid(*), pr_idx(*), pr_cnt(*), cu_sid(*), cu_shp(*), cu_bar(*), cu_cht(*), cu_scl(*), gt_sid(*), gt_open(*)
    integer(c_int32_t), intent(in) :: bc_lss(*),bc_umom(*),bc_uyarn(*),bc_hss(*)
    real(c_float), intent(in) :: pr_uss(*), bc_sicd(*), bc_siocd(*), &
      cu_rise(*), cu_span(*), cu_len(*), cu_mt(*), cu_mb(*), cu_ent(*), cu_ext(*), cu_usi(*), cu_dsi(*), &
      gt_wid(*), gt_ht(*), gt_inv(*), gt_oc(*), &
      us_dist, w_wid, w_subm, w_minel, w_coef, br_c, br_e, hw_max_in, tw_max_in, q_max_in, &
      us_lb, us_rb, ds_lb, ds_rb
    integer(c_int32_t), intent(in) :: n_ff_in, n_rc_in, n_rc_pts_in
    integer, intent(in) :: max_xs, n_xs, xs_npts(*)
    character(len=*), intent(in) :: xs_riv(*), xs_rch(*), xs_rs(*)
    real(8), intent(in) :: xs_sta(600,*), xs_elv(600,*), xs_n_sta(32,*), xs_n_val(32,*)
    integer, intent(in) :: xs_n_count(*)

    integer :: n_ff, n_rc, n_rc_pts, n_curves, max_sub_pts, n_tot, i, j, k, sid0
    real(8) :: g, knn, u_sc, z_min, z_max_hw, z_max_tw, qmax_use, hw_lo, hw_hi, hw_mid, q_calc, q_tgt, tw_val
    real(8) :: z_low_cord, br_width_eff, z_weir_min, cd_pres, cd_inlet, ke_br, s_lid, z_lid, z_bot_i
    integer :: np_us, np_ds, n_op_pts, n_w_pts, n_l_pts, i_us, i_lid
    real(8) :: us_s(512), us_z(512), us_n(512), ds_s(512), ds_z(512), ds_n(512)
    real(8) :: op_s(256), op_z_bot(256), op_z_top(256), wr_s(256), wr_z(256)
    integer(c_int32_t), allocatable :: info(:,:)
    real(c_float), allocatable :: vals(:,:), tmp_vals(:,:)
    integer :: box_id
    logical :: compatible_barrels
    real(8) :: foundation(n_pr), soffit(n_pr), station
    real(8) :: q_limit, q_bank, energy_hw
    integer :: rc, xs_u, xs_d, p
    logical :: has_ti_us, has_ti_ds, has_ti_uw, has_ti_ub, has_ti_ul

    sid0 = st_idx - 1
    g = merge(9.80665d0, 32.174d0, is_si /= 0)
    knn = merge(1.0d0, 1.485919d0, is_si /= 0)
    u_sc = merge(0.3048d0, 1.0d0, is_si /= 0)

    has_ti_us = .false.; has_ti_ds = .false.; has_ti_uw = .false.
    has_ti_ub = .false.; has_ti_ul = .false.
    if (st_idx >= 1 .and. st_idx <= n_ti) then
      if (uxc(st_idx) >= 2 .and. uxi(st_idx) >= 0 .and. uxi(st_idx) + uxc(st_idx) <= n_prof) has_ti_us = .true.
      if (dxc(st_idx) >= 2 .and. dxi(st_idx) >= 0 .and. dxi(st_idx) + dxc(st_idx) <= n_prof) has_ti_ds = .true.
      if (uwc(st_idx) >= 2 .and. uwi(st_idx) >= 0 .and. uwi(st_idx) + uwc(st_idx) <= n_prof) has_ti_uw = .true.
      if (ubc(st_idx) >= 2 .and. ubi(st_idx) >= 0 .and. ubi(st_idx) + ubc(st_idx) <= n_prof) has_ti_ub = .true.
      if (ulc(st_idx) >= 2 .and. uli(st_idx) >= 0 .and. uli(st_idx) + ulc(st_idx) <= n_prof) has_ti_ul = .true.
    end if

    reach=bridge_reach()
    ! Gather US/DS XS and structure opening profile
    np_us = 0; np_ds = 0; n_op_pts = 0; n_w_pts = 0
    if (has_ti_us) then
      np_us = min(512, uxc(st_idx))
      do i = 1, np_us
        us_s(i) = dble(prof_data(1, uxi(st_idx) + i))
        us_z(i) = dble(prof_data(2, uxi(st_idx) + i))
      end do
      call fill_prof_mann(np_us, us_s, umc(st_idx), umi(st_idx), n_prof, prof_data, us_n)
    else
      call find_bracket_xs(max_xs, n_xs, xs_riv, xs_rch, xs_rs, st_riv, st_rch, st_rs, xs_u, xs_d)
      if (xs_u>0 .and. xs_d>0) then
        reach%us=max(0.d0,dble(us_dist))
        reach%ds=max(0.d0,xs_lc(xs_u)*u_sc-reach%us-dble(w_wid))
        reach%contraction=max(0.d0,xs_ct(xs_u))
        reach%expansion=max(0.d0,xs_ex(xs_u))
        do side=1,2
          ix=merge(xs_u,xs_d,side==1)
          reach%lb(side)=xs_lb(ix)*u_sc;reach%rb(side)=xs_rb(ix)*u_sc
          reach%count(side)=min(16,xs_nin(ix))
          do j=1,reach%count(side)
            reach%left(j,side)=xs_l(j,ix)*u_sc
            reach%right(j,side)=xs_r(j,ix)*u_sc
            reach%trigger(j,side)=xs_trigger(j,ix)*u_sc
            reach%permanent(j,side)=xs_perm(j,ix)/=0
          end do
        end do
      end if
      if (xs_u > 0) then
        np_us = min(512, xs_npts(xs_u))
        us_s(1:np_us) = xs_sta(1:np_us, xs_u) * u_sc
        us_z(1:np_us) = xs_elv(1:np_us, xs_u) * u_sc
        do i = 1, np_us
          us_n(i) = 0.04d0
          if (xs_n_count(xs_u) > 0) us_n(i) = max(0.005d0, xs_n_val(1, xs_u))
          do j = 2, min(32, xs_n_count(xs_u))
            if (xs_n_val(j, xs_u) > 0.0d0 .and. us_s(i) >= xs_n_sta(j, xs_u) * u_sc - 1.0d-6) then
              us_n(i) = xs_n_val(j, xs_u)
            end if
          end do
        end do
      end if
      if (xs_d > 0) then
        np_ds = min(512, xs_npts(xs_d))
        ds_s(1:np_ds) = xs_sta(1:np_ds, xs_d) * u_sc
        ds_z(1:np_ds) = xs_elv(1:np_ds, xs_d) * u_sc
        do i = 1, np_ds
          ds_n(i) = 0.04d0
          if (xs_n_count(xs_d) > 0) ds_n(i) = max(0.005d0, xs_n_val(1, xs_d))
          do j = 2, min(32, xs_n_count(xs_d))
            if (xs_n_val(j, xs_d) > 0.0d0 .and. ds_s(i) >= xs_n_sta(j, xs_d) * u_sc - 1.0d-6) then
              ds_n(i) = xs_n_val(j, xs_d)
            end if
          end do
        end do
      end if
    end if
    if (np_ds == 0 .and. has_ti_ds) then
      np_ds = min(512, dxc(st_idx))
      do i = 1, np_ds
        ds_s(i) = dble(prof_data(1, dxi(st_idx) + i))
        ds_z(i) = dble(prof_data(2, dxi(st_idx) + i))
        if (np_us >= 1) then
          ds_n(i) = us_n(min(i, np_us))
        else
          ds_n(i) = 0.03d0
        end if
      end do
    end if
    if (np_ds == 0 .and. np_us >= 2) then
      np_ds = np_us; ds_s(1:np_ds) = us_s(1:np_us); ds_z(1:np_ds) = us_z(1:np_us); ds_n(1:np_ds) = us_n(1:np_us)
    end if

    ! Bridge opening / Weir geometry from Table Info (read weir and lid independently of ubc == 0)
    z_low_cord = 1.0d30
    z_weir_min = merge(dble(w_minel), 1.0d30, w_minel < 1.0d20)
    if (has_ti_uw) then
      n_w_pts = min(256, uwc(st_idx))
      do i = 1, n_w_pts
        wr_s(i) = dble(prof_data(1, uwi(st_idx) + i))
        wr_z(i) = dble(prof_data(2, uwi(st_idx) + i))
      end do
      z_weir_min = min(z_weir_min, minval(wr_z(1:n_w_pts)))
    end if

    if (has_ti_ub) then
      n_op_pts = min(256, ubc(st_idx))
      do i = 1, n_op_pts
        op_s(i) = dble(prof_data(1, ubi(st_idx) + i))
        op_z_bot(i) = dble(prof_data(2, ubi(st_idx) + i))
        op_z_top(i) = 1.0d30
      end do
      if (has_ti_ul) then
        do i = 1, n_op_pts
          call interp_1d_f(ulc(st_idx), prof_data, uli(st_idx), op_s(i), op_z_top(i))
          if (op_z_top(i) > op_z_bot(i) + 1.0d-4) z_low_cord = min(z_low_cord, op_z_top(i))
        end do
      end if
    else if (has_ti_ul .and. np_us >= 2) then
      ! Ground comes from US XS while Lid profile defines abutments + low chord (preserving vertical steps)
      n_l_pts = ulc(st_idx)
      i_us = 1; i_lid = 1
      do while (i_lid <= n_l_pts .and. n_op_pts < 256)
        s_lid = dble(prof_data(1, uli(st_idx) + i_lid))
        z_lid = dble(prof_data(2, uli(st_idx) + i_lid))
        do
          if (i_us > np_us .or. n_op_pts >= 256) exit
          if (us_s(i_us) >= s_lid - 1.0d-6) exit
          if (i_lid > 1) then
            z_bot_i = us_z(i_us)
            n_op_pts = n_op_pts + 1
            op_s(n_op_pts) = us_s(i_us)
            op_z_bot(n_op_pts) = z_bot_i
            call interp_1d_f(n_l_pts, prof_data, uli(st_idx), us_s(i_us), op_z_top(n_op_pts))
            if (op_z_top(n_op_pts) > z_bot_i + 1.0d-4) z_low_cord = min(z_low_cord, op_z_top(n_op_pts))
          end if
          i_us = i_us + 1
        end do
        if (i_us <= np_us) then
          if (abs(us_s(i_us) - s_lid) <= 1.0d-6) i_us = i_us + 1
        end if
        if (n_op_pts >= 256) exit
        call interp_1d_d(np_us, us_s, us_z, s_lid, z_bot_i)
        n_op_pts = n_op_pts + 1
        op_s(n_op_pts) = s_lid
        op_z_bot(n_op_pts) = z_bot_i
        op_z_top(n_op_pts) = z_lid
        if (z_lid > z_bot_i + 1.0d-4) z_low_cord = min(z_low_cord, z_lid)
        i_lid = i_lid + 1
      end do
    else if (np_us >= 2) then
      n_op_pts = min(256, np_us)
      op_s(1:n_op_pts) = us_s(1:n_op_pts)
      op_z_bot(1:n_op_pts) = us_z(1:n_op_pts)
      op_z_top(1:n_op_pts) = 1.0d30
    end if

    ! Fallback minimum invert elevation
    z_min = 1.0d30
    if (n_op_pts >= 2) z_min = min(z_min, minval(op_z_bot(1:n_op_pts)))
    if (np_us >= 2) z_min = min(z_min, minval(us_z(1:np_us)))
    ! The first forward-flow ordinate is the upstream culvert invert.
    ! Adjacent channel sections can extend below an elevated inlet.
    if (index(st_type, 'Culvert') == 1 .and. any(cu_sid(1:n_cu) == sid0)) z_min = z_weir_min
    do j = 1, n_cu
      if (cu_sid(j) == sid0) z_min = min(z_min, dble(cu_usi(j)))
    end do
    do j = 1, n_gt
      if (gt_sid(j) == sid0) z_min = min(z_min, dble(gt_inv(j)))
    end do
    if (z_min > 1.0d20) z_min = min(z_weir_min, 0.0d0)

    cd_inlet = 0.5d0
    cd_pres = 0.8d0; ke_br = dble(br_c) + dble(br_e)
    do j = 1, n_bc
      if (bc_sid(j) == sid0) then
        ! A single transition at the low chord applies to a level opening,
        ! the standard-step method, and an automatic inlet coefficient.
        ! User-specified inlet control and composite methods are separate.
        reach%standard_pressure = pressure_eg==0 .and. bc_lss(j)/=0 .and. bc_umom(j)==0 .and. bc_uyarn(j)==0 .and. &
            bc_hss(j)==0 .and. .not.ieee_is_finite(bc_sicd(j)) .and. n_op_pts>=2 .and. &
            np_us>=2 .and. np_ds>=2 .and. z_low_cord<1.d20 .and. all(reach%rb>reach%lb)
        if (reach%standard_pressure) then
          do i=1,n_op_pts
            if (op_z_top(i)<=op_z_bot(i)) cycle
            if (abs(op_z_top(i)-z_low_cord)>1.d-6) reach%standard_pressure=.false.
          end do
        end if
        if (ieee_is_finite(bc_siocd(j)) .and. bc_siocd(j) > 0) cd_pres = dble(bc_siocd(j))
        if (ieee_is_finite(bc_sicd(j)) .and. bc_sicd(j) > 0) cd_inlet = dble(bc_sicd(j))
      end if
    end do
    br_width_eff = max(10.0d0, dble(w_wid))
    if (reach%standard_pressure) br_width_eff=max(0.d0,dble(w_wid))

    ! Pier profiles may extend below ground. Only the portion within
    ! the opening at this pier station displaces water.
    foundation=1.d30
    soffit=-1.d30
    do j=1,n_pr
      if (pr_sid(j)/=sid0 .or. n_op_pts<2) cycle
      station=dble(pr_uss(j))
      if (station<op_s(1) .or. station>op_s(n_op_pts)) cycle
      call interp_1d_d(n_op_pts,op_s,op_z_bot,station,foundation(j))
      call interp_1d_d(n_op_pts,op_s,op_z_top,station,soffit(j))
    end do

    n_ff = max(10, min(100, n_ff_in)) + 1
    n_rc = max(1, min(100, n_rc_in))
    n_rc_pts = max(5, min(60, n_rc_pts_in))

    z_max_hw = dble(hw_max_in)
    if (.not. ieee_is_finite(z_max_hw) .or. z_max_hw <= z_min + 0.5d0) then
      if (np_us >= 2) then
        z_max_hw = maxval(us_z(1:np_us))
      else
        z_max_hw = z_min + 20.0d0
      end if
    end if
    z_max_tw = dble(tw_max_in)
    if (.not. ieee_is_finite(z_max_tw) .or. z_max_tw <= z_min + 0.5d0) z_max_tw = z_max_hw

    ! A roadway may have different barrel shapes in parallel. Evaluate
    ! the rectangular group at the same approach energy as the other
    ! barrels and the road, summing all flows before solving for stage.
    compatible_barrels=.true.
    do j=1,n_cu
      if (cu_sid(j)/=sid0.or.cu_shp(j)/=1) cycle
      if (cu_bar(j)<1.or.cu_cht(j)/=1.or.cu_scl(j)/=1) compatible_barrels=.false.
      if (cu_mt(j)/=cu_mb(j).or..not.(min(cu_rise(j),cu_len(j),cu_mt(j))>0.0)) compatible_barrels=.false.
      if (.not.(min(cu_ent(j),cu_ext(j))>=0.0)) compatible_barrels=.false.
      if (.not.ieee_is_finite(cu_usi(j)).or..not.ieee_is_finite(cu_dsi(j))) compatible_barrels=.false.
    end do
    box_id = 0
    if (index(st_type, 'Culvert') == 1 .and. any(cu_sid(1:n_cu)==sid0)) then
      do j = 1, n_cu
        if (cu_sid(j) /= sid0) cycle
        if (cu_shp(j) /= 2 .or. cu_cht(j) /= 8) cycle
        if (.not. compatible_barrels) cycle
        if (count(cu_sid(1:n_cu)==sid0 .and. cu_shp(1:n_cu)==2) /= 1) cycle
        if (any(cu_sid(1:n_cu)==sid0 .and. cu_shp(1:n_cu)/=2 .and. cu_shp(1:n_cu)/=1)) cycle
        if (cu_scl(j) < 1 .or. cu_scl(j) > 3 .or. cu_bar(j) < 1) cycle
        if (.not. (min(cu_rise(j),cu_span(j),cu_len(j),cu_mt(j)) > 0.0)) cycle
        if (.not. (min(cu_ent(j),cu_ext(j)) >= 0.0)) cycle
        ! A different bottom roughness requires composite conveyance.
        if (cu_mb(j) /= cu_mt(j)) cycle
        if (.not. ieee_is_finite(cu_usi(j)) .or. .not. ieee_is_finite(cu_dsi(j))) cycle
        box_id = j
      end do
    end if

    qmax_use = dble(q_max_in)
    if (.not. ieee_is_finite(qmax_use) .or. qmax_use <= 1.0d-3) then
      qmax_use = eval_struct_q(z_max_hw, z_min, sid0, st_type, g, knn, br_width_eff, &
        np_us, us_s, us_z, us_n, np_ds, ds_s, ds_z, ds_n, &
        n_op_pts, op_s, op_z_bot, op_z_top, n_w_pts, wr_s, wr_z, &
        z_low_cord, z_weir_min, dble(w_coef), dble(w_subm), cd_pres, ke_br, &
        n_pr, pr_sid, pr_idx, pr_cnt, n_pdat, pier_data, &
        n_cu, cu_sid, cu_shp, cu_rise, cu_span, cu_len, cu_mt, cu_ent, cu_ext, cu_usi, cu_dsi, cu_bar, &
        n_gt, gt_sid, gt_wid, gt_ht, gt_inv, gt_oc, gt_open, .true., cd_inlet, box_id, cu_scl, foundation, soffit, reach)
    end if
    qmax_use = max(qmax_use, 10.0d0)

    ! Cluster ordinates below pressurization. Separate the barrel scale
    ! from the much larger roadway overflow to resolve shallow discharges.
    q_bank = 0.d0
    if (box_id > 0) then
      j = box_id
      q_bank = cu_bar(j)*dble(cu_rise(j))*dble(cu_span(j))*sqrt(g*dble(cu_rise(j)))
      do j=1,n_cu
        if (cu_sid(j)/=sid0.or.cu_shp(j)/=1) cycle
        q_bank=q_bank+cu_bar(j)*(.25d0*acos(-1.d0))*dble(cu_rise(j))**2*sqrt(g*dble(cu_rise(j)))
      end do
      if (q_bank >= qmax_use) q_bank = 0.d0
    end if
    n_curves = 1 + n_rc
    allocate(info(2, n_curves), tmp_vals(2, n_curves * max(n_ff, n_rc_pts)))
    n_tot = 0

    ! Curve 1: Free Flow (0 .. qmax_use -> HW)
    info(1, 1) = n_tot
    info(2, 1) = n_ff
    q_limit=0.d0
    if (reach%standard_pressure .and. z_low_cord>z_min .and. z_low_cord<1.d20 .and. index(st_type,'Bridge')==1) then
      q_limit = eval_struct_q(z_low_cord, z_min, sid0, st_type, g, knn, br_width_eff, &
            np_us, us_s, us_z, us_n, np_ds, ds_s, ds_z, ds_n, &
            n_op_pts, op_s, op_z_bot, op_z_top, n_w_pts, wr_s, wr_z, &
            z_low_cord, z_weir_min, dble(w_coef), dble(w_subm), cd_pres, ke_br, &
            n_pr, pr_sid, pr_idx, pr_cnt, n_pdat, pier_data, &
            n_cu, cu_sid, cu_shp, cu_rise, cu_span, cu_len, cu_mt, cu_ent, cu_ext, cu_usi, cu_dsi, cu_bar, &
            n_gt, gt_sid, gt_wid, gt_ht, gt_inv, gt_oc, gt_open, .true., cd_inlet, box_id, cu_scl, foundation, soffit, reach)
    end if
    do k = 1, n_ff
      if (k == 1) then
        q_tgt = 0.0d0; hw_mid = z_min
      else
        q_tgt = structure_ordinate(k, n_ff, qmax_use, q_bank)
        hw_lo = z_min; hw_hi = z_max_hw + 20.0d0
        if (q_limit>=q_tgt) hw_hi=z_low_cord
        do p = 1, 36
          hw_mid = 0.5d0 * (hw_lo + hw_hi)
          energy_hw=hw_mid
          if (box_id > 0) energy_hw=hw_mid+approach_head(np_us,us_s,us_z,hw_mid,q_tgt,g)
          q_calc = eval_struct_q(energy_hw, z_min, sid0, st_type, g, knn, br_width_eff, &
            np_us, us_s, us_z, us_n, np_ds, ds_s, ds_z, ds_n, &
            n_op_pts, op_s, op_z_bot, op_z_top, n_w_pts, wr_s, wr_z, &
            z_low_cord, z_weir_min, dble(w_coef), dble(w_subm), cd_pres, ke_br, &
            n_pr, pr_sid, pr_idx, pr_cnt, n_pdat, pier_data, &
            n_cu, cu_sid, cu_shp, cu_rise, cu_span, cu_len, cu_mt, cu_ent, cu_ext, cu_usi, cu_dsi, cu_bar, &
            n_gt, gt_sid, gt_wid, gt_ht, gt_inv, gt_oc, gt_open, .true., cd_inlet, box_id, cu_scl, foundation, soffit, reach, q_tgt)
          if (q_calc < q_tgt) then; hw_lo = hw_mid; else; hw_hi = hw_mid; end if
        end do
        hw_mid = 0.5d0 * (hw_lo + hw_hi)
      end if
      n_tot = n_tot + 1
      tmp_vals(1, n_tot) = real(q_tgt, c_float)
      tmp_vals(2, n_tot) = real(hw_mid, c_float)
    end do

    ! Curves 2..1+n_rc: Submerged Rating Curves for TW steps from z_min + dTW .. z_max_tw
    max_sub_pts = 0
    do j = 1, n_rc
      tw_val = z_min + (z_max_tw - z_min) * dble(j) / dble(n_rc)
      info(1, 1 + j) = n_tot
      info(2, 1 + j) = n_rc_pts
      max_sub_pts = max(max_sub_pts, n_rc_pts)
      q_limit=0.d0
      if (reach%standard_pressure .and. z_low_cord>max(z_min,tw_val) .and. z_low_cord<1.d20 .and. index(st_type,'Bridge')==1) then
        q_limit = eval_struct_q(z_low_cord, tw_val, sid0, st_type, g, knn, br_width_eff, &
              np_us, us_s, us_z, us_n, np_ds, ds_s, ds_z, ds_n, &
              n_op_pts, op_s, op_z_bot, op_z_top, n_w_pts, wr_s, wr_z, &
              z_low_cord, z_weir_min, dble(w_coef), dble(w_subm), cd_pres, ke_br, &
              n_pr, pr_sid, pr_idx, pr_cnt, n_pdat, pier_data, &
              n_cu, cu_sid, cu_shp, cu_rise, cu_span, cu_len, cu_mt, cu_ent, cu_ext, cu_usi, cu_dsi, cu_bar, &
              n_gt, gt_sid, gt_wid, gt_ht, gt_inv, gt_oc, gt_open, .false., cd_inlet, box_id, cu_scl, foundation, soffit, reach)
      end if
      do k = 1, n_rc_pts
        if (k == 1) then
          q_tgt = 0.0d0; hw_mid = tw_val
        else
          q_tgt = structure_ordinate(k, n_rc_pts, qmax_use, q_bank)
          hw_lo = tw_val; hw_hi = max(z_max_hw, tw_val) + 25.0d0
          if (q_limit>=q_tgt) hw_hi=z_low_cord
          do p = 1, 36
            hw_mid = 0.5d0 * (hw_lo + hw_hi)
            energy_hw=hw_mid
            if (box_id > 0) energy_hw=hw_mid+approach_head(np_us,us_s,us_z,hw_mid,q_tgt,g)
            q_calc = eval_struct_q(energy_hw, tw_val, sid0, st_type, g, knn, br_width_eff, &
              np_us, us_s, us_z, us_n, np_ds, ds_s, ds_z, ds_n, &
              n_op_pts, op_s, op_z_bot, op_z_top, n_w_pts, wr_s, wr_z, &
              z_low_cord, z_weir_min, dble(w_coef), dble(w_subm), cd_pres, ke_br, &
              n_pr, pr_sid, pr_idx, pr_cnt, n_pdat, pier_data, &
              n_cu, cu_sid, cu_shp, cu_rise, cu_span, cu_len, cu_mt, cu_ent, cu_ext, cu_usi, cu_dsi, cu_bar, &
              n_gt, gt_sid, gt_wid, gt_ht, gt_inv, gt_oc, gt_open, .false., cd_inlet, box_id, &
                  cu_scl, foundation, soffit, reach, q_tgt)
            if (q_calc < q_tgt) then; hw_lo = hw_mid; else; hw_hi = hw_mid; end if
          end do
          hw_mid = 0.5d0 * (hw_lo + hw_hi)
        end if
        n_tot = n_tot + 1
        tmp_vals(1, n_tot) = real(q_tgt, c_float)
        tmp_vals(2, n_tot) = real(hw_mid, c_float)
      end do
    end do

    allocate(vals(2, n_tot))
    vals = tmp_vals(:, 1:n_tot)

    rc = gp_h5_ensure_group(fid, cstr_f('/' // trim(tbl_path)))
    rc = gp_h5_write_i32_2d(fid, cstr_f('/' // trim(tbl_path) // '/Info'), n_curves, 2, info)
    rc = gp_h5_write_f32_2d(fid, cstr_f('/' // trim(tbl_path) // '/Values'), n_tot, 2, vals)

    ! Attributes required by HDF5 structure property tables contract
    rc = gp_h5_set_attr_i32(fid, cstr_f(trim(tbl_path)), cstr_f('IB Curve Number'), ib_num)
    rc = gp_h5_set_attr_i32(fid, cstr_f(trim(tbl_path)), cstr_f('SSN ID'), snn_id)
    rc = gp_h5_set_attr_i32(fid, cstr_f(trim(tbl_path)), cstr_f('Number Curves'), n_curves)
    rc = gp_h5_set_attr_i32(fid, cstr_f(trim(tbl_path)), cstr_f('Free Flow points'), n_ff)
    rc = gp_h5_set_attr_i32(fid, cstr_f(trim(tbl_path)), cstr_f('Max number Submerged points'), max_sub_pts)
    rc = gp_h5_set_attr_i32(fid, cstr_f(trim(tbl_path)), cstr_f('Total number points'), n_tot)
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(trim(tbl_path)), cstr_f('Friction Slope Method'), cstr_f('Average Conveyance'))
    rc = gp_h5_set_attr_str_scalar(fid, cstr_f(trim(tbl_path)), cstr_f('Encroachment'), cstr_f('False'))
    rc = gp_h5_set_attr_timestamp(fid, cstr_f(trim(tbl_path)), cstr_f('Edited Date/Time'))

    deallocate(info, tmp_vals, vals)
    if (n_ti < 0 .or. us_dist < -1.0d9 .or. us_lb < -1.0d9 .or. us_rb < -1.0d9 .or. &
        ds_lb < -1.0d9 .or. ds_rb < -1.0d9) return
  end subroutine compute_and_write_one_struct_htab

  subroutine fill_prof_mann(np, sta, m_cnt, m_idx, n_prof, prof_data, out_n)
    integer, intent(in) :: np, m_cnt, m_idx, n_prof
    real(8), intent(in) :: sta(np)
    real(c_float), intent(in) :: prof_data(2, *)
    real(8), intent(out) :: out_n(np)
    integer :: i, j
    out_n = 0.04d0
    if (m_cnt <= 0 .or. m_idx + m_cnt > n_prof) return
    do i = 1, np
      do j = m_cnt, 1, -1
        if (sta(i) >= dble(prof_data(1, m_idx + j)) - 1.0d-6) then
          out_n(i) = max(0.005d0, dble(prof_data(2, m_idx + j)))
          exit
        end if
      end do
    end do
  end subroutine fill_prof_mann

  subroutine interp_1d_f(n, pdat, idx0, x, y_out)
    integer, intent(in) :: n, idx0
    real(c_float), intent(in) :: pdat(2, *)
    real(8), intent(in) :: x
    real(8), intent(out) :: y_out
    integer :: i
    real(8) :: x0, x1, y0, y1
    y_out = dble(pdat(2, idx0 + 1))
    if (x <= dble(pdat(1, idx0 + 1))) return
    if (x >= dble(pdat(1, idx0 + n))) then; y_out = dble(pdat(2, idx0 + n)); return; end if
    do i = 1, n - 1
      x0 = dble(pdat(1, idx0 + i)); x1 = dble(pdat(1, idx0 + i + 1))
      if (x >= x0 .and. x <= x1) then
        y0 = dble(pdat(2, idx0 + i)); y1 = dble(pdat(2, idx0 + i + 1))
        y_out = y0 + (y1 - y0) * (x - x0) / max(x1 - x0, 1.0d-12)
        return
      end if
    end do
  end subroutine interp_1d_f

  subroutine interp_1d_d(n, xarr, yarr, x, y_out)
    integer, intent(in) :: n
    real(8), intent(in) :: xarr(*), yarr(*)
    real(8), intent(in) :: x
    real(8), intent(out) :: y_out
    integer :: i
    real(8) :: x0, x1, y0, y1
    if (n <= 0) then; y_out = 0.0d0; return; end if
    y_out = yarr(1)
    if (x <= xarr(1)) return
    if (x >= xarr(n)) then; y_out = yarr(n); return; end if
    do i = 1, n - 1
      x0 = xarr(i); x1 = xarr(i + 1)
      if (x >= x0 .and. x <= x1) then
        y0 = yarr(i); y1 = yarr(i + 1)
        y_out = y0 + (y1 - y0) * (x - x0) / max(x1 - x0, 1.0d-12)
        return
      end if
    end do
  end subroutine interp_1d_d

  subroutine find_bracket_xs(max_xs, n_xs, xs_riv, xs_rch, xs_rs, r_riv, r_rch, r_rs, xs_u, xs_d)
    integer, intent(in) :: max_xs, n_xs
    character(len=*), intent(in) :: xs_riv(max_xs), xs_rch(max_xs), xs_rs(max_xs), r_riv, r_rch, r_rs
    integer, intent(out) :: xs_u, xs_d
    integer :: i, ios
    real(8) :: target_rs, rs_val, best_u, best_d
    xs_u = 0; xs_d = 0
    read(r_rs, *, iostat=ios) target_rs
    if (ios /= 0) return
    best_u = 1.0d30; best_d = 1.0d30
    do i = 1, n_xs
      if (trim(adjustl(xs_riv(i))) /= trim(adjustl(r_riv)) .or. &
          trim(adjustl(xs_rch(i))) /= trim(adjustl(r_rch))) cycle
      read(xs_rs(i), *, iostat=ios) rs_val
      if (ios /= 0) cycle
      if (rs_val > target_rs .and. rs_val - target_rs < best_u) then
        best_u = rs_val - target_rs; xs_u = i
      else if (rs_val < target_rs .and. target_rs - rs_val < best_d) then
        best_d = target_rs - rs_val; xs_d = i
      end if
    end do
  end subroutine find_bracket_xs

  pure real(8) function structure_ordinate(point, count, qmax, q_bank) result(q)
    integer, intent(in) :: point, count
    real(8), intent(in) :: qmax, q_bank
    real(8) :: fraction
    fraction = dble(point-1)/dble(count-1)
    if (q_bank <= 0.d0) then
      q = qmax*fraction**1.35d0
    else if (fraction <= 0.5d0) then
      q = q_bank*(2.d0*fraction)**2
    else
      q = q_bank*(qmax/q_bank)**(2.d0*fraction-1.d0)
    end if
  end function structure_ordinate

  ! FHWA HDS-5, third edition (2012), Appendix A, Table A.1, chart 8.
  ! Upstream and downstream depths are measured from their own inverts.
  real(8) function box_flow(scale, rise, span, length, rough, ke, kx, fall, head, tail, g, knn) result(flow)
    integer, intent(in) :: scale
    real(8), intent(in) :: rise, span, length, rough, ke, kx, fall, head, tail, g, knn
    real(8), parameter :: factors(4,3) = reshape([ &
        .026d0, 1.d0, .0347d0, .81d0, &
        .061d0, .75d0, .0400d0, .80d0, &
        .061d0, .75d0, .0423d0, .82d0], [4,3])
    real(8) :: k, m, c, y, x, q, qlo, qhi, qscale, h35, h40, yc
    real(8) :: inlet, outlet, af, pf, slope, ku, lambda
    integer :: iter
    flow = 0.d0
    if (min(head,rise,span,length,g,knn) <= 0.d0 .or. head+fall <= tail) return
    if (scale < 1 .or. scale > 3) return
    k=factors(1,scale); m=factors(2,scale); c=factors(3,scale); y=factors(4,scale)
    af=span*rise
    pf=2.d0*(span+rise)
    slope = fall/length
    ku = merge(1.d0/sqrt(.3048d0),1.d0,g < 15.d0)
    qscale = af*sqrt(rise)/ku
    lambda = 2.d0*g*length*(rough/knn)**2/(af/pf)**(4.d0/3.d0)
    ! Join the critical-energy and submerged polynomial branches.
    yc=((3.5d0*qscale/span)**2/g)**(1.d0/3.d0)
    h35=1.5d0*yc/rise+k*3.5d0**m-.5d0*slope
    h40=c*16.d0+y-.5d0*slope
    qlo=0.d0
    qhi=qscale*max(4.d0,sqrt(max(0.d0,(head/rise-y+.5d0*slope)/c)))
    do iter=1,25
      q=.5d0*(qlo+qhi)
      x=q/qscale
      if (x>=4.d0) then
        inlet=c*x*x+y-.5d0*slope
      else if (x>3.5d0) then
        inlet=h35+(h40-h35)*2.d0*(x-3.5d0)
      else
        yc=((q/span)**2/g)**(1.d0/3.d0)
        inlet=1.5d0*yc/rise+k*x**m-.5d0*slope
      end if
      if (inlet*rise>head) then
        qhi=q
        cycle
      end if
      if (tail>=rise) then
        outlet=tail-fall+(ke+kx+lambda)*(q/af)**2/(2.d0*g)
      else
        if (x>3.5d0) yc=((q/span)**2/g)**(1.d0/3.d0)
        outlet=barrel_head(q,yc)
      end if
      if (outlet>head) then
        qhi=q
      else
        qlo=q
      end if
    end do
    flow=.5d0*(qlo+qhi)
  contains
    ! Subcritical standard steps from the outlet, including the friction
    ! slope on each end. At the crown continue on the pressure branch.
    real(8) function barrel_head(discharge,crit) result(energy)
      real(8), intent(in) :: discharge,crit
      real(8) :: dx,depth,lo,hi,ac,pc,vh,sf,sf0,vf,full_sf,base,goal,v0,loss
      integer :: j,step,nstep
      vf=(discharge/af)**2/(2.d0*g)
      full_sf=lambda*vf/length
      if (crit>=rise) then
        energy=rise-fall+(1.d0+ke+lambda)*vf
        return
      end if
      depth=max(tail,crit)
      ac=span*depth; pc=span+2.d0*depth
      v0=(discharge/ac)**2/(2.d0*g)
      sf0=(rough*discharge/(knn*ac))**2/(ac/pc)**(4.d0/3.d0)
      energy=max(depth+v0,tail+kx*v0)-fall
      nstep=max(4,min(40,ceiling(length/rise)))
      dx=length/nstep
      do step=1,nstep
        base=-fall+step*dx*slope
        goal=energy+.5d0*dx*sf0
        if (base+rise+vf <= goal+.5d0*dx*full_sf) then
          energy=energy+(nstep+1-step)*dx*full_sf+ke*vf
          return
        end if
        lo=crit; hi=rise
        do j=1,17
          depth=.5d0*(lo+hi)
          ac=span*depth; pc=span+2.d0*depth
          vh=(discharge/ac)**2/(2.d0*g)
          sf=(rough*discharge/(knn*ac))**2/(ac/pc)**(4.d0/3.d0)
          loss=goal+.5d0*dx*sf
          if (base+depth+vh>loss) then
            hi=depth
          else
            lo=depth
          end if
        end do
        energy=base+depth+vh
        sf0=sf
      end do
      energy=energy+ke*vh
    end function barrel_head
  end function box_flow


  ! Subcritical approach velocity head. The bound is the critical
  ! velocity head A/(2*T), using the actual wetted top width.
  real(8) function approach_head(n, s, z, stage, q, g) result(vh)
    integer, intent(in) :: n
    real(8), intent(in) :: s(*), z(*), stage, q, g
    real(8) :: h0,h1,dx,area,width
    integer :: i
    vh=0.d0
    if (g<=0.d0 .or. n<2) return
    area=0.d0
    width=0.d0
    do i=1,n-1
      h0=stage-z(i)
      h1=stage-z(i+1)
      if (max(h0,h1)<=0.d0) cycle
      dx=max(0.d0,s(i+1)-s(i))
      if (min(h0,h1)<0.d0) dx=dx*max(h0,h1)/abs(h1-h0)
      area=area+0.5d0*dx*(max(h0,0.d0)+max(h1,0.d0))
      width=width+dx
    end do
    if (min(area,width)>0.d0) vh=min((q/area)**2/g,area/width)*.5d0
  end function approach_head

  !> Evaluate total structure discharge (bridge opening, weir overflow, culvert
  !> groups, and open gates) for headwater `hw` and tailwater `tw`.
  real(8) function eval_struct_q(hw, tw, sid0, st_type, g, knn, w_eff, &
      np_us, us_s, us_z, us_n, np_ds, ds_s, ds_z, ds_n, &
      n_op_pts, op_s, op_z_bot, op_z_top, n_w_pts, wr_s, wr_z, &
      z_low_cord, z_weir_min, c_weir, max_subm, cd_pres, ke_br, &
      n_pr, pr_sid, pr_idx, pr_cnt, n_pdat, pier_data, &
      n_cu, cu_sid, cu_shp, cu_rise, cu_span, cu_len, cu_mt, cu_ent, cu_ext, cu_usi, cu_dsi, cu_bar, &
      n_gt, gt_sid, gt_wid, gt_ht, gt_inv, gt_oc, gt_open, is_free, inlet_coef, box_id, cu_scl, foundation, soffit, reach, target)
    real(8), optional, intent(in) :: target
    real(8) :: approach_energy
    type(bridge_reach), optional, intent(in) :: reach
    real(8) :: alpha_us,alpha_ds
    real(8) :: rough, resistance, up_loss, down_loss, vt, vu, vd, kb
    real(8), optional, intent(in) :: foundation(*),soffit(*)
    integer, optional, intent(in) :: box_id
    integer(c_int32_t), optional, intent(in) :: cu_scl(*)
    integer :: active_box
    real(8), optional, intent(in) :: inlet_coef
    real(8) :: cd_up
    real(8), intent(in) :: hw, tw, g, knn, w_eff, z_low_cord, z_weir_min, c_weir, max_subm, cd_pres, ke_br
    integer, intent(in) :: sid0, np_us, np_ds, n_op_pts, n_w_pts, n_pr, n_pdat, n_cu, n_gt
    character(len=*), intent(in) :: st_type
    logical, intent(in) :: is_free
    real(8), intent(in) :: us_s(*), us_z(*), us_n(*), ds_s(*), ds_z(*), ds_n(*), &
      op_s(*), op_z_bot(*), op_z_top(*), wr_s(*), wr_z(*)
    integer(c_int32_t), intent(in) :: pr_sid(*), pr_idx(*), pr_cnt(*), cu_sid(*), cu_shp(*), cu_bar(*), gt_sid(*), gt_open(*)
    real(c_float), intent(in) :: pier_data(2,*), cu_rise(*), cu_span(*), cu_len(*), cu_mt(*), &
        cu_ent(*), cu_ext(*), cu_usi(*), cu_dsi(*), &
      gt_wid(*), gt_ht(*), gt_inv(*), gt_oc(*)

    real(8) :: q_op, q_weir, q_culv, q_gate, area_op, wp_op, tw_op, dh, h_sub, area_us, K_us, area_ds, K_ds
    real(8) :: sub_r, sub_f, area_c, h_c, tail, wp_c, tw_c, r_h, ke, kf, q_in, q_out
    real(8) :: z_bot_min, ws_lo, ws_hi, ws_c, ec, area_p, wp_p, tw_p
    integer :: i, j, nb, k_it
    logical :: is_bridge,standard_pressure

    if (hw <= tw + 1.0d-9 .and. .not. is_free) then
      eval_struct_q = 0.0d0; return
    end if

    standard_pressure=.false.
    if (present(reach)) standard_pressure=reach%standard_pressure
    is_bridge = .false.
    if (len(st_type) >= 6) then
      if (st_type(1:6) == 'Bridge') is_bridge = .true.
    end if

    ! 1. Bridge opening / channel flow (open-channel critical depth or pressure/orifice when HW > low chord)
    q_op = 0.0d0
    if (n_op_pts >= 2 .and. is_bridge) then
      z_bot_min = minval(op_z_bot(1:n_op_pts))
      if (is_free .and. (hw <= z_low_cord .or. z_low_cord > 1.0d20)) then
        ! Solve for critical water surface ws_c inside the bridge opening: E(ws_c) = ws_c + A/(2T) = hw
        ws_lo = z_bot_min
        ws_hi = min(hw, z_low_cord)
        do k_it = 1, 8
          ws_c = 0.5d0 * (ws_lo + ws_hi)
          call wetted_opening(ws_c)
          ec = ws_c + area_op / (2.0d0 * tw_op)
          if (ec < hw) then; ws_lo = ws_c; else; ws_hi = ws_c; end if
        end do
        ws_c = 0.5d0 * (ws_lo + ws_hi)
      else
        ws_c = min(hw, z_low_cord)
      end if
      call wetted_opening(ws_c)

      if (area_op > 1.0d-6) then
        if (hw <= z_low_cord .or. z_low_cord > 1.0d20) then
          if (is_free) then
            q_op = area_op * sqrt(g * area_op / max(tw_op, 1.0d-3)) / sqrt(1.0d0 + 0.5d0 * ke_br)
          else
            dh = max(0.0d0, hw - tw)
            q_op = area_op * sqrt(2.0d0 * g * dh / max(1.0d0 + ke_br, 1.05d0))
          end if
        else
          ! Limit discharge by both inlet and outlet controls. An unsubmerged
          ! outlet does not set the downstream energy grade to the low chord.
          cd_up = 0.5d0
          if (present(inlet_coef)) cd_up = inlet_coef
          h_sub = max(0.0d0, hw - 0.5d0 * (z_low_cord + z_bot_min))
          q_op = cd_up * area_op * sqrt(2.0d0 * g * h_sub)
          if (.not. is_free) then
            q_op = min(q_op, cd_pres * area_op * sqrt(2.0d0 * g * max(0.0d0, hw - tw)))
          end if
        end if
      end if
      if (standard_pressure.and.area_op>1.d-6) then
        call bridge_section(np_us,us_s,us_z,us_n,knn,hw,reach,1,area_us,K_us,alpha_us)
        if (.not.is_free .and. tw>=z_low_cord .and. area_us>0.d0) then
          ! Fully submerged bridge. Use the active approach area to convert
          ! stage to total head at the inlet. Overtopping has its own flow.
          vu=1.d0/(2.d0*g*area_us**2)
          resistance=1.d0/(2.d0*g*(cd_pres*area_op)**2)-vu
          if (resistance>0.d0) then
            q_op=sqrt(max(0.d0,hw-tw)/resistance)
            if (present(target)) then
              ! Both flow paths share the approach velocity head at the
              ! total flow being inverted, including any surface overflow.
              approach_energy=hw+target**2*vu
              q_op=cd_pres*area_op*sqrt(2.d0*g*max(0.d0,approach_energy-tw))
            end if
          end if
        end if
        if (.not.is_free .and. hw<=z_low_cord) then
          call bridge_section(np_ds,ds_s,ds_z,ds_n,knn,tw,reach,2,area_ds,K_ds,alpha_ds)
          if (min(K_us,K_ds,wp_op)>1.d-6) then
            rough=max(.005d0,us_n(minloc(us_z(1:np_us),dim=1)))
            kb=knn*area_op*(area_op/wp_op)**(2.d0/3.d0)/rough
            vt=1.d0/(2.d0*g*area_op**2)
            vu=alpha_us/(2.d0*g*area_us**2)
            vd=alpha_ds/(2.d0*g*area_ds**2)
            up_loss=reach%contraction*abs(vt-vu)+4.d0*reach%us/(K_us+kb)**2
            down_loss=reach%expansion*abs(vt-vd)+4.d0*reach%ds/(K_ds+kb)**2
            resistance=vd-vu+up_loss+max(0.d0,w_eff)/kb**2+down_loss
            if (resistance>0.d0) q_op=sqrt((hw-tw)/resistance)
          end if
        end if
      end if
      ! Bound flow by upstream/downstream XS conveyance when XS profiles available
      if (.not.standard_pressure .and. np_us >= 2 .and. np_ds >= 2) then
        call eval_xs_geom(np_us, us_s, us_z, us_n, knn, hw, area_us, K_us)
        if (.not. is_free) then
          call eval_xs_geom(np_ds, ds_s, ds_z, ds_n, knn, tw, area_ds, K_ds)
          if (K_us > 1.0d-6 .and. K_ds > 1.0d-6) then
            q_op = min(q_op, sqrt(max(0.0d0, hw - tw) / (1.0d0/(2.0d0*g*max(area_op,0.1d0)**2) + 10.0d0/(0.5d0*(K_us+K_ds))**2)))
          end if
        else if (K_us > 1.0d-6 .and. hw > z_bot_min + 0.1d0) then
          ! Limit free-flow discharge by upstream approach energy/friction head
          q_op = min(q_op, K_us * sqrt(0.004d0))
          area_ds = area_us
        end if
      end if
      if (w_eff < 0.0d0) q_op = 0.0d0
    end if

    active_box = 0
    if (present(box_id) .and. present(cu_scl)) active_box = box_id

    ! 2. Roadway / Inline / Lateral Weir Overflow
    q_weir = 0.0d0
    if (n_w_pts >= 2 .and. hw > z_weir_min) then
      do i = 1, n_w_pts - 1
        if (active_box > 0 .and. count(cu_sid(1:n_cu)==sid0)==1) then
          call culvert_weir_seg(wr_s(i), wr_z(i), wr_s(i+1), wr_z(i+1), hw, tw, c_weir, max_subm, is_free, h_sub)
        else
          call eval_weir_seg(wr_s(i), wr_z(i), wr_s(i+1), wr_z(i+1), hw, tw, c_weir, max_subm, is_free, h_sub)
        end if
        q_weir = q_weir + h_sub
      end do
    else if (hw > z_weir_min .and. w_eff > 0.0d0) then
      h_sub = hw - z_weir_min
      sub_f = 1.0d0
      if (.not. is_free .and. tw > z_weir_min) then
        sub_r = max(0.0d0, min(1.0d0, (tw - z_weir_min) / max(h_sub, 1.0d-6)))
        sub_f = max(0.0d0, 1.0d0 - sub_r ** 1.5d0) ** 0.385d0
      end if
      q_weir = sub_f * c_weir * w_eff * (h_sub ** 1.5d0)
    end if

    ! 3. Use HDS-5 for eligible box groups and the existing approximation otherwise.
    q_culv = 0.0d0
    do j = 1, n_cu
      if (cu_sid(j) /= sid0) cycle
      nb = max(1, cu_bar(j))
      if (hw <= dble(cu_usi(j))) cycle
      h_c = hw - dble(cu_usi(j))
      if (j == active_box .and. present(cu_scl)) then
        tail = merge(0.d0, max(tw-dble(cu_dsi(j)),0.d0), is_free)
        q_culv = q_culv + nb*box_flow(cu_scl(j),dble(cu_rise(j)),dble(cu_span(j)), &
            dble(cu_len(j)),dble(cu_mt(j)),dble(cu_ent(j)),dble(cu_ext(j)), &
            dble(cu_usi(j))-dble(cu_dsi(j)),h_c,tail,g,knn)
        cycle
      end if
      call eval_pipe_section(merge('Circular', 'Box     ', cu_shp(j) == 1), dble(cu_rise(j)), dble(cu_span(j)), &
                             min(h_c, dble(cu_rise(j))), area_c, wp_c, tw_c)
      if (area_c <= 1.0d-6) cycle
      ! Inlet control (orifice/unsubmerged weir blend)
      q_in = 0.62d0 * area_c * sqrt(2.0d0 * g * max(0.0d0, h_c - 0.5d0 * min(h_c, dble(cu_rise(j)))))
      ! Outlet control (Darcy/Manning barrel + entrance + exit loss)
      r_h = area_c / max(wp_c, 1.0d-6)
      kf = 2.0d0 * g * (dble(cu_mt(j)) ** 2) * dble(cu_len(j)) / ((knn ** 2) * (r_h ** (4.0d0 / 3.0d0)))
      ke = dble(cu_ent(j)) + dble(cu_ext(j))
      dh = merge(max(0.0d0, hw - max(dble(cu_dsi(j)) + 0.5d0*min(h_c,dble(cu_rise(j))), dble(cu_usi(j)))), &
                 max(0.0d0, hw - max(tw, dble(cu_dsi(j)) + 0.5d0*min(h_c,dble(cu_rise(j))))), is_free)
      q_out = area_c * sqrt(2.0d0 * g * dh / max(1.0d0 + ke + kf, 1.0d-3))
      ! When discharge is into tailwater, the specified exit loss already
      ! accounts for the barrel velocity head. Keep the free-outlet bound.
      if (active_box>0 .and. cu_shp(j)==1 .and. .not.is_free) then
        tail=max(tw-dble(cu_dsi(j)),0.d0)
        if (tail>0.5d0*min(h_c,dble(cu_rise(j)))) then
          q_out=area_c*sqrt(2.d0*g*dh/max(ke+kf,1.d-3))
          dh=max(0.d0,hw-dble(cu_dsi(j))-.5d0*min(h_c,dble(cu_rise(j))))
          q_out=min(q_out,area_c*sqrt(2.d0*g*dh/(1.d0+dble(cu_ent(j))+kf)))
        end if
      end if
      q_culv = q_culv + dble(nb) * min(q_in, q_out)
    end do

    ! 4. Gate Groups (sluice/radial/orifice when open)
    q_gate = 0.0d0
    do j = 1, n_gt
      if (gt_sid(j) /= sid0) cycle
      if (hw <= dble(gt_inv(j))) cycle
      nb = max(1, gt_open(j))
      area_c = dble(gt_wid(j)) * dble(gt_ht(j))
      dh = merge(max(0.0d0, hw - (dble(gt_inv(j)) + 0.5d0 * dble(gt_ht(j)))), max(0.0d0, hw - tw), is_free)
      q_gate = q_gate + dble(nb) * max(0.3d0, dble(gt_oc(j))) * area_c * sqrt(2.0d0 * g * dh)
    end do

    eval_struct_q = q_op + q_weir + q_culv + q_gate
  contains
    subroutine wetted_opening(stage)
      real(8), intent(in) :: stage
      if (standard_pressure) then
        call integrate_wet_opening(n_op_pts, op_s, op_z_bot, op_z_top, stage, area_op, wp_op, tw_op)
        call calc_pier_blockage(stage, sid0, n_pr, pr_sid, pr_idx, pr_cnt, n_pdat, pier_data, &
            area_p, wp_p, tw_p, foundation, soffit)
      else
        call integrate_br_opening(n_op_pts, op_s, op_z_bot, op_z_top, stage, area_op, wp_op, tw_op)
        call calc_pier_blockage(stage, sid0, n_pr, pr_sid, pr_idx, pr_cnt, n_pdat, pier_data, area_p, wp_p, tw_p)
      end if
      area_op = max(0.0d0, area_op - area_p)
      wp_op   = wp_op + wp_p
      tw_op   = max(1.0d-3, tw_op - tw_p)
    end subroutine wetted_opening
  end function eval_struct_q

  !> Integrate submerged pier blockage area, added wetted perimeter, and top width
  !> for all piers attached to structure index `sid0` at water surface `ws`.
  subroutine calc_pier_blockage(ws, sid0, n_pr, pr_sid, pr_idx, pr_cnt, n_pdat, pier_data, area_p, wp_p, tw_p, foundation, soffit)
    real(8), optional, intent(in) :: foundation(*),soffit(*)
    real(8), intent(in) :: ws
    integer, intent(in) :: sid0, n_pr, n_pdat
    integer(c_int32_t), intent(in) :: pr_sid(*), pr_idx(*), pr_cnt(*)
    real(c_float), intent(in) :: pier_data(2,*)
    real(8), intent(out) :: area_p, wp_p, tw_p
    integer :: j, k, i0, cnt
    real(8) :: z0, z1, w0, w1, za, zb, wa, wb, floor_z, top_z
    area_p = 0.0d0; wp_p = 0.0d0; tw_p = 0.0d0
    do j = 1, n_pr
      if (pr_sid(j) /= sid0) cycle
      i0 = pr_idx(j) + 1; cnt = pr_cnt(j)
      if (cnt < 2 .or. i0 < 1 .or. i0 + cnt - 1 > n_pdat) cycle
      floor_z=-1.d30
      top_z=ws
      if (present(foundation)) then
        floor_z=foundation(j)
      else
        if (ws>dble(pier_data(2,i0))) tw_p=tw_p+dble(pier_data(1,i0))
      end if
      if (present(soffit)) top_z=min(top_z,soffit(j))
      if (top_z<=floor_z) cycle
      do k = 1, cnt - 1
        w0 = dble(pier_data(1, i0 + k - 1)); z0 = dble(pier_data(2, i0 + k - 1))
        w1 = dble(pier_data(1, i0 + k));     z1 = dble(pier_data(2, i0 + k))
        za = max(floor_z,min(z0,z1)); zb = min(top_z,max(z0,z1))
        if (zb > za + 1.0d-9) then
          if (abs(z1 - z0) > 1.0d-9) then
            wa = w0 + (w1 - w0) * (za - z0) / (z1 - z0)
            wb = w0 + (w1 - w0) * (zb - z0) / (z1 - z0)
          else
            wa = w0; wb = w1
          end if
          if (present(foundation).and.zb==top_z) tw_p=tw_p+wb
          area_p = area_p + 0.5d0 * (wa + wb) * (zb - za)
          wp_p = wp_p + 2.0d0 * (zb - za)
        end if
      end do
    end do
  end subroutine calc_pier_blockage

  !> Integrate bridge opening flow area, wetted perimeter, and top width between
  !> bottom bed profile `zb` and low-chord ceiling `zt` at stage `ws`.
  subroutine integrate_br_opening(n, s, zb, zt, ws, area_v, wp_v, tw_v)
    integer, intent(in) :: n
    real(8), intent(in) :: s(n), zb(n), zt(n), ws
    real(8), intent(out) :: area_v, wp_v, tw_v
    integer :: i
    real(8) :: dx, d0, d1, h0, h1
    area_v = 0.0d0; wp_v = 0.0d0; tw_v = 0.0d0
    do i = 1, n - 1
      dx = abs(s(i+1) - s(i))
      if (dx <= 1.0d-9) cycle
      h0 = min(ws, zt(i)) - zb(i)
      h1 = min(ws, zt(i+1)) - zb(i+1)
      d0 = max(0.0d0, h0); d1 = max(0.0d0, h1)
      if (d0 > 0.0d0 .or. d1 > 0.0d0) then
        area_v = area_v + 0.5d0 * (d0 + d1) * dx
        wp_v = wp_v + hypot(dx, zb(i+1) - zb(i))
        tw_v = tw_v + dx
      end if
    end do
  end subroutine integrate_br_opening



  !> Integrate bridge opening flow area, wetted perimeter, and top width between
  !> bottom bed profile `zb` and low-chord ceiling `zt` at stage `ws`.
  subroutine integrate_wet_opening(n, s, zb, zt, ws, area_v, wp_v, tw_v)
    integer, intent(in) :: n
    real(8), intent(in) :: s(n), zb(n), zt(n), ws
    real(8), intent(out) :: area_v, wp_v, tw_v
    integer :: i, j, pieces
    real(8) :: dx, f(3), a, b, h0, h1, frac, slope
    area_v = 0.d0; wp_v = 0.d0; tw_v = 0.d0
    do i=1,n-1
      dx=abs(s(i+1)-s(i))
      if (dx<=1.d-9) cycle
      ! On each side of a water/soffit intersection the net depth is
      ! affine. Only integrate the portion above the bed.
      f(1)=0.d0; f(2)=1.d0; pieces=1
      if (ws>min(zt(i),zt(i+1)) .and. ws<max(zt(i),zt(i+1))) then
        f(2)=(ws-zt(i))/(zt(i+1)-zt(i))
        f(3)=1.d0; pieces=2
      end if
      slope=hypot(dx,zb(i+1)-zb(i))
      do j=1,pieces
        a=f(j); b=f(j+1)
        h0=min(ws,(1.d0-a)*zt(i)+a*zt(i+1))-((1.d0-a)*zb(i)+a*zb(i+1))
        h1=min(ws,(1.d0-b)*zt(i)+b*zt(i+1))-((1.d0-b)*zb(i)+b*zb(i+1))
        if (max(h0,h1)<=0.d0) cycle
        frac=b-a
        if (min(h0,h1)<0.d0) frac=frac*max(h0,h1)/abs(h1-h0)
        area_v=area_v+.5d0*frac*dx*(max(0.d0,h0)+max(0.d0,h1))
        wp_v=wp_v+slope*frac
        tw_v=tw_v+dx*frac
      end do
    end do
  end subroutine integrate_wet_opening

  !> Evaluate wetted area and Manning conveyance for a station-elevation profile.
  ! Active subsections at the approach and exit. Combine velocities using
  ! discharge fractions, and do not smear an ineffective block across stages.
  subroutine bridge_section(n,s,z,mn,knn,ws,reach,side,area,convey,alpha)
    integer,intent(in) :: n,side
    real(8),intent(in) :: s(n),z(n),mn(n),knn,ws
    type(bridge_reach),intent(in) :: reach
    real(8),intent(out) :: area,convey,alpha
    real(8) :: aa(3),kk(3),perim,az,cut(36),x0,x1,dx,h0,h1,f,midpoint,rough,frac,radius
    integer :: i,j,k,zone,previous,ncut
    logical :: blocked
    aa=0.d0;kk=0.d0;az=0.d0;perim=0.d0;previous=0;rough=1.d0
    do i=1,n-1
      if (s(i+1)<=s(i)) cycle
      cut(1:2)=s(i:i+1);ncut=2
      call split(reach%lb(side));call split(reach%rb(side))
      do j=1,reach%count(side)
        if (ws>reach%trigger(j,side).and..not.reach%permanent(j,side)) cycle
        call split(reach%left(j,side));call split(reach%right(j,side))
      end do
      do k=1,ncut-1
        x0=cut(k);x1=cut(k+1);dx=x1-x0
        midpoint=.5d0*(x0+x1)
        if (dx<=0.d0) cycle
        blocked=.false.
        do j=1,reach%count(side)
          if (ws>reach%trigger(j,side).and..not.reach%permanent(j,side)) cycle
          if (midpoint>=reach%left(j,side).and.midpoint<=reach%right(j,side)) blocked=.true.
        end do
        if (blocked) cycle
        zone=2
        if (midpoint<reach%lb(side)) zone=1
        if (midpoint>reach%rb(side)) zone=3
        if (zone/=previous.or.abs(mn(i)-rough)>1.d-10) then
          call flush_zone()
          rough=max(.005d0,mn(i));previous=zone
        end if
        f=(z(i+1)-z(i))/(s(i+1)-s(i))
        h0=ws-z(i)-f*(x0-s(i));h1=ws-z(i)-f*(x1-s(i))
        if (max(h0,h1)<=0.d0) cycle
        frac=1.d0
        if (min(h0,h1)<0.d0) frac=max(h0,h1)/abs(h1-h0)
        az=az+.5d0*dx*frac*(max(0.d0,h0)+max(0.d0,h1))
        perim=perim+hypot(dx,dx*f)*frac
      end do
    end do
    call flush_zone()
    area=sum(aa);convey=sum(kk);alpha=1.d0
    if (convey>1.d-12) then
      alpha=0.d0
      do j=1,3
        if (aa(j)>1.d-12) alpha=alpha+(kk(j)/convey)**3*(area/aa(j))**2
      end do
      alpha=max(1.d0,alpha)
    end if
  contains
    subroutine split(x)
      real(8),intent(in):: x
      integer :: l
      if (x<=cut(1).or.x>=cut(ncut)) return
      do l=2,ncut
        if (x==cut(l)) return
        if (x<cut(l)) then
          cut(l+1:ncut+1)=cut(l:ncut)
          ncut=ncut+1;cut(l)=x
          return
        end if
      end do
    end subroutine
    subroutine flush_zone()
      if (az>0.d0.and.perim>0.d0.and.previous>0) then
        radius=az/perim
        aa(previous)=aa(previous)+az
        kk(previous)=kk(previous)+knn*az*radius**(2.d0/3.d0)/rough
      end if
      az=0.d0;perim=0.d0
    end subroutine
  end subroutine bridge_section

  subroutine eval_xs_geom(n, s, z, mn, knn, ws, area_v, K_v)
    integer, intent(in) :: n
    real(8), intent(in) :: s(n), z(n), mn(n), knn, ws
    real(8), intent(out) :: area_v, K_v
    integer :: i
    real(8) :: dx, d0, d1, a, p
    area_v = 0.0d0; K_v = 0.0d0
    do i = 1, n - 1
      dx = abs(s(i+1) - s(i))
      d0 = max(0.0d0, ws - z(i)); d1 = max(0.0d0, ws - z(i+1))
      if (dx > 1.0d-9 .and. (d0 > 0.0d0 .or. d1 > 0.0d0)) then
        a = 0.5d0 * (d0 + d1) * dx
        p = hypot(dx, z(i+1) - z(i))
        area_v = area_v + a
        K_v = K_v + (knn / max(0.005d0, mn(i))) * a * ((a / max(p, 1.0d-6)) ** (2.0d0 / 3.0d0))
      end if
    end do
  end subroutine eval_xs_geom

  !> Evaluate Villemonte-submerged broad-crested weir discharge over one crest segment.
  subroutine eval_weir_seg(s0, z0, s1, z1, hw, tw, cw, max_subm, is_free, q_seg)
    real(8), intent(in) :: s0, z0, s1, z1, hw, tw, cw, max_subm
    logical, intent(in) :: is_free
    real(8), intent(out) :: q_seg
    real(8) :: L, h0, h1, h_avg, sub_r, sub_f
    L = abs(s1 - s0)
    h0 = max(0.0d0, hw - z0); h1 = max(0.0d0, hw - z1)
    h_avg = 0.5d0 * (h0 + h1)
    if (L <= 1.0d-9 .or. h_avg <= 1.0d-9) then; q_seg = 0.0d0; return; end if
    sub_f = 1.0d0
    if (.not. is_free .and. tw > 0.5d0 * (z0 + z1)) then
      sub_r = max(0.0d0, min(max_subm, (tw - 0.5d0 * (z0 + z1)) / h_avg))
      sub_f = max(0.0d0, 1.0d0 - sub_r ** 1.5d0) ** 0.385d0
    end if
    q_seg = sub_f * cw * L * (h_avg ** 1.5d0)
  end subroutine eval_weir_seg

  subroutine culvert_weir_seg(s0, z0, s1, z1, hw, tw, cw, max_subm, is_free, q_seg)
    real(8), intent(in) :: s0, z0, s1, z1, hw, tw, cw, max_subm
    logical, intent(in) :: is_free
    real(8), intent(out) :: q_seg
    real(8) :: L, h0, h1, h_avg, sub_r, sub_f
    L = abs(s1 - s0)
    h0 = max(0.0d0, hw - z0); h1 = max(0.0d0, hw - z1)
    h_avg = 0.5d0 * (h0 + h1)
    if (L <= 1.0d-9 .or. h_avg <= 1.0d-9) then; q_seg = 0.0d0; return; end if
    sub_f = 1.0d0
    if (.not. is_free .and. tw > 0.5d0 * (z0 + z1)) then
      sub_r=max(0.d0,min(1.d0,(tw-0.5d0*(z0+z1))/h_avg))
      if (max_subm>0.d0 .and. max_subm<1.d0 .and. sub_r>max_subm) then
        ! Continue at the effective loss coefficient at the switching
        ! point. Quadratic losses imply Q proportional to sqrt(delta H).
        sub_f=(1.d0-max_subm**1.5d0)**.385d0*sqrt((1.d0-sub_r)/(1.d0-max_subm))
      else
        sub_f=max(0.d0,1.d0-sub_r**1.5d0)**.385d0
      end if
    end if
    q_seg = sub_f * cw * L * (h_avg ** 1.5d0)
  end subroutine culvert_weir_seg

end module geom_2d_pipe_struct_mod
