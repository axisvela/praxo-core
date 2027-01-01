module praxo_correlation_refs
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, json_children, json_kind, json_text
  use praxo_correlation_types
  use praxo_correlation_json
  use praxo_correlation_profile
  use praxo_correlation_snapshot_util
  implicit none
  private
  public :: correlation_add_causal_link, correlation_add_domain_ref
contains
  subroutine correlation_add_causal_link(snapshot_json, link_json, untrusted, &
      result_json, error)
    character(*), intent(in) :: snapshot_json, link_json
    logical, intent(in) :: untrusted
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: validated, item_json, item_key, item_key2
    character(:), allocatable :: out, items, child_json
    type(json_document) :: doc
    integer, allocatable :: children(:)
    integer :: node, i, count_existing
    logical :: first, duplicate
    result_json = ''
    call correlation_validate(snapshot_json, .false., validated, error)
    if (error%failed()) return
    call correlation_validate_link_full(link_json, untrusted, item_json, item_key, error)
    if (error%failed()) return
    call corr_parse_value(validated, doc, error)
    if (error%failed()) return
    node = corr_field(doc, 1, 'causalLinks')
    duplicate = .false.
    count_existing = 0
    if (node > 0) then
      children = json_children(doc, node)
      count_existing = size(children)
      do i = 1, size(children)
        call correlation_validate_link_full(corr_child_text(doc, children(i)), &
          .false., child_json, item_key2, error)
        if (error%failed()) return
        if (same_string(item_key, item_key2)) then
          duplicate = .true.
          exit
        end if
      end do
    end if
    if (duplicate) then
      result_json = validated
      return
    end if
    if (count_existing >= CORRELATION_MAX_CAUSAL_LINKS) then
      call correlation_fail(error, CORRELATION_INVALID, 'causalLinks limit reached')
      return
    end if
    out = '{'
    first = .true.
    call corr_copy_object(doc, 1, out, first, 'causalLinks', '')
    items = '['
    if (node > 0) then
      children = json_children(doc, node)
      do i = 1, size(children)
        if (i > 1) items = items//','
        items = items//corr_child_text(doc, children(i))
      end do
    end if
    if (count_existing > 0) items = items//','
    items = items//item_json//']'
    call corr_member(out, first, 'causalLinks', items)
    out = out//'}'
    call correlation_validate(out, .false., result_json, error)
  end subroutine

  subroutine correlation_add_domain_ref(snapshot_json, ref_json, untrusted, &
      result_json, error)
    character(*), intent(in) :: snapshot_json, ref_json
    logical, intent(in) :: untrusted
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: validated, item_json, item_key, item_key2
    character(:), allocatable :: out, items, child_json, rebuilt
    type(json_document) :: doc
    integer, allocatable :: children(:)
    integer :: node, i, count_existing
    logical :: first, duplicate, existing_verified, item_verified, merged
    result_json = ''
    call correlation_validate(snapshot_json, .false., validated, error)
    if (error%failed()) return
    call correlation_validate_ref_full(ref_json, '', untrusted, item_json, item_key, error)
    if (error%failed()) return
    call corr_ref_verified(item_json, error, item_verified)
    if (error%failed()) return
    call corr_parse_value(validated, doc, error)
    if (error%failed()) return
    node = corr_field(doc, 1, 'domainRefs')
    duplicate = .false.
    count_existing = 0
    if (node > 0) then
      children = json_children(doc, node)
      count_existing = size(children)
      do i = 1, size(children)
        call correlation_validate_ref_full(corr_child_text(doc, children(i)), '', &
          .false., child_json, item_key2, error)
        if (error%failed()) return
        if (same_string(item_key, item_key2)) then
          duplicate = .true.
          exit
        end if
      end do
    end if
    if (.not. duplicate .and. count_existing >= CORRELATION_MAX_DOMAIN_REFS) then
      call correlation_fail(error, CORRELATION_INVALID, 'domainRefs limit reached')
      return
    end if
    out = '{'
    first = .true.
    call corr_copy_object(doc, 1, out, first, 'domainRefs', '')
    items = '['
    if (node > 0) then
      children = json_children(doc, node)
      do i = 1, size(children)
        call correlation_validate_ref_full(corr_child_text(doc, children(i)), '', &
          .false., child_json, item_key2, error)
        if (error%failed()) return
        if (duplicate .and. same_string(item_key, item_key2)) then
          call corr_ref_verified(child_json, error, existing_verified)
          if (error%failed()) return
          merged = existing_verified .and. item_verified
          call corr_ref_rebuild(child_json, merged, rebuilt, error)
          if (error%failed()) return
          child_json = rebuilt
        end if
        if (i > 1) items = items//','
        items = items//child_json
      end do
    end if
    if (.not. duplicate) then
      if (count_existing > 0) items = items//','
      items = items//item_json
    end if
    items = items//']'
    call corr_member(out, first, 'domainRefs', items)
    out = out//'}'
    call correlation_validate(out, .false., result_json, error)
  end subroutine
end module praxo_correlation_refs
