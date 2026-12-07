from django.contrib.auth.views import LoginView, LogoutView
from django.urls import path

from desk import views

urlpatterns = [
    path("accounts/login/", LoginView.as_view(template_name="desk/login.html")),
    path("accounts/logout/", LogoutView.as_view()),
    path("drafts/", views.drafts),
    path("drafts/<int:pk>/review/", views.review),
]
