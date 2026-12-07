from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("desk", "0001_initial")]
    operations = [
        migrations.AddField(
            model_name="draft",
            name="idempotency_key",
            field=models.CharField(blank=True, max_length=120, null=True),
        ),
        migrations.AddConstraint(
            model_name="draft",
            constraint=models.UniqueConstraint(fields=("tenant", "idempotency_key"),
                                               name="desk_unique_tenant_idempotency"),
        ),
    ]
