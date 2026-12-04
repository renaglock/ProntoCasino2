import re
from typing import Annotated, Literal
from pydantic import BaseModel, ConfigDict, Field, HttpUrl, StringConstraints, field_validator, model_validator


class Input(BaseModel):
    model_config = ConfigDict(extra='forbid', str_strip_whitespace=True)


class Login(Input):
    email: str = Field(min_length=3, max_length=254)
    password: Annotated[str, StringConstraints(strip_whitespace=False, min_length=1, max_length=256)]


class Register(Login):
    name: str = Field(min_length=1, max_length=100)
    password: Annotated[str, StringConstraints(strip_whitespace=False, min_length=8, max_length=256)]

    @field_validator('email')
    @classmethod
    def institutional_address(cls, email):
        address = email.lower()
        local, _, domain = address.partition('@')
        atom = r"[a-z0-9!#$%&'*+/=?^_`{|}~-]+"
        if domain != 'uct.cl' or len(local) > 64 or not re.fullmatch(atom + r'(?:\.' + atom + r')*', local):
            raise ValueError('Usa un correo institucional @uct.cl')
        return address


class Refresh(Input):
    refresh_token: str = Field(min_length=20, max_length=256)


class Item(Input):
    product_id: str = Field(min_length=1, max_length=80)
    quantity: int = Field(strict=True, ge=1, le=50)


class CreateOrder(Input):
    note: str = Field(default="",max_length=500)
    items: list[Item] = Field(min_length=1, max_length=50)
    payment_method: Literal['wallet','card']
    card_id: str | None = Field(default=None,min_length=1,max_length=80)

    @model_validator(mode='after')
    def no_duplicates(self):
        if (self.payment_method=='card') != (self.card_id is not None):
            raise ValueError('Elige una tarjeta solo cuando pagues con tarjeta')
        if len({i.product_id for i in self.items}) != len(self.items):
            raise ValueError('Cada producto debe aparecer una sola vez')
        return self


class Resolve(Input):
    code: str = Field(min_length=10, max_length=256)


class VerifyPickup(Resolve):
    order_id: str | None = Field(default=None,min_length=1,max_length=80)


class Deliver(Input):
    verification_token: str = Field(min_length=20,max_length=256)


class CancelOrder(Input):
    reason: str = Field(min_length=3,max_length=500)


class Status(Input):
    status: Literal['confirmed', 'ready']


class ProductInput(Input):
    unit_cost: int | None = Field(default=None,strict=True,ge=0,le=1_000_000)
    name: str = Field(min_length=1,max_length=150)
    description: str = Field(default='',max_length=1000)
    ingredients: str = Field(default='',max_length=1000)
    category: str = Field(min_length=1,max_length=100)
    price: int = Field(strict=True,ge=0,le=1_000_000)
    stock: int = Field(strict=True,ge=0,le=1_000_000)
    offer_price: int | None = Field(default=None,strict=True,ge=0,le=1_000_000)
    offer_label: str = Field(default="",max_length=100)
    image_url: HttpUrl | None = None
    active: bool = True

    @model_validator(mode='after')
    def https_image(self):
        if self.offer_price is not None and self.offer_price >= self.price:
            raise ValueError('La oferta debe ser menor al precio regular')
        if self.image_url and self.image_url.scheme != 'https':
            raise ValueError('La imagen debe usar HTTPS')
        return self


class ProductEdit(Input):
    unit_cost: int | None = Field(default=None,strict=True,ge=0,le=1_000_000)
    stock: int | None = Field(default=None, strict=True, ge=0, le=1_000_000)
    ingredients: str | None = Field(default=None,max_length=1000)
    offer_price: int | None = Field(default=None,strict=True,ge=0,le=1_000_000)
    offer_label: str | None = Field(default=None,max_length=100)
    name: str | None = Field(default=None,min_length=1,max_length=150)
    description: str | None = Field(default=None,max_length=1000)
    category: str | None = Field(default=None,min_length=1,max_length=100)
    price: int | None = Field(default=None,strict=True,ge=0,le=1_000_000)
    active: bool | None = None

    @model_validator(mode='after')
    def no_explicit_null(self):
        if any(getattr(self, k) is None for k in self.model_fields_set if k not in {"offer_price", "unit_cost"}):
            raise ValueError('No se permiten valores nulos')
        return self


class Stock(Input):
    delta: int = Field(strict=True,ge=-1_000_000,le=1_000_000)


class AddDemoCard(Input):
    name: str = Field(default='Tarjeta demo',min_length=1,max_length=40)


class TopUp(Input):
    card_id: str = Field(min_length=1,max_length=80)
    amount: int = Field(strict=True,ge=1,le=1_000_000)
