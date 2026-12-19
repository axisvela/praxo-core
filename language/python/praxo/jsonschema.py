from __future__ import annotations

import json
from dataclasses import dataclass, field
from typing import Any

from ._regex import compile_pattern


@dataclass
class ValidationError:
    path: str
    message: str


@dataclass
class Schema:
    type: str = ""
    properties: dict[str, Schema] = field(default_factory=dict)
    required: list[str] = field(default_factory=list)
    items: Schema | None = None
    enum: list[Any] = field(default_factory=list)
    min_length: int = 0
    max_length: int = 0
    minimum: float = 0
    maximum: float = 0
    pattern: str = ""
    description: str = ""

    @classmethod
    def from_dict(cls, raw: dict[str, Any] | None) -> Schema:
        if raw is None:
            raw = {}
        _validate_schema_shape(raw)
        items = raw.get("items")
        properties = raw.get("properties")
        required = raw.get("required")
        enum = raw.get("enum")
        return cls(
            type=raw.get("type") or "",
            properties={
                key: cls.from_dict(value)
                for key, value in (properties or {}).items()
            },
            required=list(required or []),
            items=cls.from_dict(items) if isinstance(items, dict) else None,
            enum=list(enum or []),
            min_length=raw.get("minLength") or 0,
            max_length=raw.get("maxLength") or 0,
            minimum=float(raw.get("minimum") or 0),
            maximum=float(raw.get("maximum") or 0),
            pattern=raw.get("pattern") or "",
            description=raw.get("description") or "",
        )

    def validate(self, data: Any) -> list[ValidationError]:
        errors: list[ValidationError] = []
        self._validate(data, "$", errors)
        return errors

    def _validate(
        self, data: Any, path: str, errors: list[ValidationError]
    ) -> None:
        if data is None:
            if self.type:
                errors.append(ValidationError(path, f"expected {self.type}, got null"))
            else:
                self._validate_enum(data, path, errors)
            return

        if not self.type:
            self._validate_enum(data, path, errors)
            return

        if self.type == "object":
            if not isinstance(data, dict):
                errors.append(ValidationError(path, "expected object"))
                return
            for name in self.required:
                if name not in data:
                    errors.append(
                        ValidationError(f"{path}.{name}", "required field missing")
                    )
            for key, schema in self.properties.items():
                if key in data:
                    schema._validate(data[key], f"{path}.{key}", errors)
            self._validate_enum(data, path, errors)
            return

        if self.type == "array":
            if not isinstance(data, list):
                errors.append(ValidationError(path, "expected array"))
                return
            if self.items is not None:
                for index, item in enumerate(data):
                    self.items._validate(item, f"{path}[{index}]", errors)
            self._validate_enum(data, path, errors)
            return

        if self.type == "string":
            if not isinstance(data, str):
                errors.append(ValidationError(path, "expected string"))
                return
            length = len(data)
            if self.min_length > 0 and length < self.min_length:
                errors.append(
                    ValidationError(
                        path,
                        f"min length {self.min_length}, got {length}",
                    )
                )
            if self.max_length > 0 and length > self.max_length:
                errors.append(
                    ValidationError(
                        path,
                        f"max length {self.max_length}, got {length}",
                    )
                )
            if self.pattern:
                try:
                    matched = compile_pattern(self.pattern).search(data) is not None
                except ValueError as exc:
                    errors.append(
                        ValidationError(
                            path, f"invalid pattern '{self.pattern}': {exc}"
                        )
                    )
                else:
                    if not matched:
                        errors.append(
                            ValidationError(
                                path, f"pattern '{self.pattern}' not matched"
                            )
                        )
            self._validate_enum(data, path, errors)
            return

        if self.type in ("number", "integer"):
            if isinstance(data, bool) or not isinstance(data, (int, float)):
                errors.append(ValidationError(path, "expected number"))
                return
            if self.type == "integer" and isinstance(data, float) and not data.is_integer():
                errors.append(ValidationError(path, f"expected integer, got {data}"))
                return
            self._validate_enum(data, path, errors)
            if self.minimum != 0 and data < self.minimum:
                errors.append(
                    ValidationError(
                        path, f"value {data} below minimum {self.minimum}"
                    )
                )
            if self.maximum != 0 and data > self.maximum:
                errors.append(
                    ValidationError(
                        path, f"value {data} above maximum {self.maximum}"
                    )
                )
            return

        if self.type == "boolean":
            if not isinstance(data, bool):
                errors.append(ValidationError(path, "expected boolean"))
                return
            self._validate_enum(data, path, errors)
            return

    def _validate_enum(
        self, data: Any, path: str, errors: list[ValidationError]
    ) -> None:
        if self.enum and not any(
            _json_value_equal(item, data) for item in self.enum
        ):
            errors.append(
                ValidationError(path, f"value not in enum: {self.enum}")
            )


def _json_value_equal(left: Any, right: Any) -> bool:
    if isinstance(left, bool) or isinstance(right, bool):
        return (
            isinstance(left, bool)
            and isinstance(right, bool)
            and left == right
        )
    if isinstance(left, (int, float)) and isinstance(right, (int, float)):
        return left == right
    if left is None or right is None:
        return left is None and right is None
    if isinstance(left, str) or isinstance(right, str):
        return isinstance(left, str) and isinstance(right, str) and left == right
    if isinstance(left, dict) or isinstance(right, dict):
        if not (isinstance(left, dict) and isinstance(right, dict)):
            return False
        if left.keys() != right.keys():
            return False
        return all(
            _json_value_equal(left[key], right[key]) for key in left
        )
    if isinstance(left, list) or isinstance(right, list):
        if not (isinstance(left, list) and isinstance(right, list)):
            return False
        return len(left) == len(right) and all(
            _json_value_equal(a, b) for a, b in zip(left, right)
        )
    return type(left) is type(right) and left == right


def _validate_schema_shape(raw: Any) -> None:
    if raw is None:
        return
    if not isinstance(raw, dict):
        raise ValueError("schema must be an object")
    for keyword in ("type", "pattern", "description"):
        value = raw.get(keyword)
        if value is not None and not isinstance(value, str):
            raise ValueError(f"invalid schema {keyword}")
    properties = raw.get("properties")
    if properties is not None:
        if not isinstance(properties, dict):
            raise ValueError("invalid schema properties")
        for child in properties.values():
            if child is not None and not isinstance(child, dict):
                raise ValueError("invalid schema property")
            _validate_schema_shape(child)
    items = raw.get("items")
    if items is not None:
        if not isinstance(items, dict):
            raise ValueError("invalid schema items")
        _validate_schema_shape(items)
    required = raw.get("required")
    if required is not None:
        if not isinstance(required, list) or any(
            not isinstance(item, str) for item in required
        ):
            raise ValueError("invalid schema required")
    enum = raw.get("enum")
    if enum is not None and not isinstance(enum, list):
        raise ValueError("invalid schema enum")
    for keyword in ("minLength", "maxLength"):
        value = raw.get(keyword)
        if value is not None and (
            isinstance(value, bool) or not isinstance(value, int)
        ):
            raise ValueError(f"invalid schema {keyword}")
    for keyword in ("minimum", "maximum"):
        value = raw.get(keyword)
        if value is not None and (
            isinstance(value, bool) or not isinstance(value, (int, float))
        ):
            raise ValueError(f"invalid schema {keyword}")


def from_json(raw: str | bytes) -> Schema:
    if isinstance(raw, bytes):
        raw = raw.decode("utf-8")
    try:
        parsed = json.loads(raw)
    except json.JSONDecodeError as error:
        raise ValueError(f"invalid schema JSON: {error}") from error
    return Schema.from_dict(parsed)


def validate(schema: Schema | dict[str, Any], data: Any) -> list[ValidationError]:
    if isinstance(schema, dict):
        schema = Schema.from_dict(schema)
    return schema.validate(data)
