def merge_sorted(a, b):
    """Merge two sorted lists into a single sorted list.

    Runs in O(len(a) + len(b)) time by walking both lists once
    with a two-pointer merge, the same technique used in merge sort.
    Duplicate values are preserved.

    Args:
        a: A list sorted in ascending order.
        b: A list sorted in ascending order.

    Returns:
        A new list containing every element of a and b, sorted ascending.

    Raises:
        ValueError: If either input is not sorted in ascending order.

    Examples:
        >>> merge_sorted([1, 4, 7], [2, 3, 9])
        [1, 2, 3, 4, 7, 9]
        >>> merge_sorted([], [5])
        [5]
        >>> merge_sorted([1, 2, 2], [2, 3])
        [1, 2, 2, 2, 3]
    """
    if any(a[i] > a[i + 1] for i in range(len(a) - 1)):
        raise ValueError("first list is not sorted in ascending order")
    if any(b[i] > b[i + 1] for i in range(len(b) - 1)):
        raise ValueError("second list is not sorted in ascending order")

    merged = []
    i = j = 0
    while i < len(a) and j < len(b):
        if a[i] <= b[j]:
            merged.append(a[i])
            i += 1
        else:
            merged.append(b[j])
            j += 1

    # One list is exhausted; drain the remainder of the other.
    merged.extend(a[i:])
    merged.extend(b[j:])
    return merged