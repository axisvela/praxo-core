from django.conf import settings
from django.db import models


class Membership(models.Model):
    user = models.OneToOneField(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    tenant = models.CharField(max_length=80)


class Draft(models.Model):
    tenant = models.CharField(max_length=80)
    owner = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT)
    ticket_id = models.CharField(max_length=80)
    proposal = models.TextField()
    trace = models.JSONField(default=list)
    state = models.CharField(max_length=20, default="pending")
    idempotency_key = models.CharField(max_length=120, null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        permissions = [("review_draft", "Can review another user's resolution draft")]
        constraints = [
            models.UniqueConstraint(fields=["tenant", "idempotency_key"], name="desk_unique_tenant_idempotency"),
        ]


class Audit(models.Model):
    draft = models.ForeignKey(Draft, on_delete=models.PROTECT)
    actor = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT)
    action = models.CharField(max_length=20)
    created_at = models.DateTimeField(auto_now_add=True)
